# Руководство 2. Claude Code: установка и настройка Frigate на Hetzner VPS

**Проект:** Miveralta CCTV  
**Назначение:** дать Claude Code точный план безопасного развёртывания Frigate на существующем Hetzner VPS, подключить четыре Dahua IPC-HFW2441S-S через IPsec VPN и хранить записи движения локально.

Это руководство — задание для Claude Code. Его нужно открыть в рабочем репозитории и выполнять поэтапно.

---

## 1. Цель и границы проекта

Итоговая система должна состоять только из:

- четырёх Dahua IPC-HFW2441S-S;
- Keenetic Giga II на участке;
- site-to-site IPsec IKEv2;
- существующего Hetzner VPS;
- Docker Compose;
- Frigate;
- существующего reverse proxy с HTTPS.

**Frigate — единственное приложение видеонаблюдения.** Не разрабатывать собственную NVR-платформу.

### Не создавать

- FastAPI backend;
- React frontend;
- PostgreSQL;
- отдельный Python Worker;
- собственный Telegram Bot;
- MQTT broker и собственный Event Engine;
- собственный архив, timeline или ZIP Export Engine;
- S3 uploader;
- microSD Recovery Engine;
- собственные Analytics, Audit Log, Daily Reports или Self-Healing Platform.

Не устанавливать Home Assistant, Redis, Celery, Kubernetes или дополнительные сервисы без отдельного согласования.

### Требуемый результат

1. Live View четырёх камер в Frigate.
2. Motion detection средствами Frigate, без object detection/AI.
3. Запись только сегментов, связанных с движением; непрерывный архив не нужен.
4. Просмотр архива через Frigate UI.
5. Доступ через HTTPS reverse proxy и встроенную авторизацию Frigate.
6. RTSP камер доступен только через VPN, не из публичного интернета.
7. Docker автоматически запускает Frigate после перезагрузки VPS.

---

## 2. Существующий сервер: обязательная предварительная проверка

**Ничего не менять до аудита.** На VPS уже работают другие приложения. Их нельзя останавливать, пересоздавать, переименовывать, перемещать или подключать к новым сетям без необходимости.

Известные параметры на момент последней инвентаризации:

| Параметр | Значение |
|---|---|
| OS | Debian 13 Trixie |
| Hostname | `ubuntu-4gb-hel1-1` |
| Kernel | `6.12.88+deb13-cloud-amd64` |
| Public IPv4 | `204.168.164.33` |
| CPU | 4 vCPU AMD EPYC-Rome |
| RAM | 7.6 GiB |
| Root disk | 38 GB |
| Свободно на root disk | около 9.9 GB на момент проверки |
| Дополнительное хранилище | выбран объём 100 GB, фактическое подключение/mount нужно проверить |
| Docker | уже установлен, работает с другими приложениями |
| strongSwan | 6.0.1, `charon-systemd`, `swanctl` |
| UFW | включён, default incoming deny |
| IPv4 forwarding | уже включён |
| VPN subnet | `192.168.50.0/24` |
| Docker CCTV subnet | зарезервирована `10.20.0.0/24` |
| Frigate planned IP | `10.20.0.10` |

Существующие Docker networks, которые были обнаружены ранее:

```text
bridge                         172.17.0.0/16
web-folders_default            172.18.0.0/16
solfeo-proxy                   172.19.0.0/16
solfeo-production_database     172.20.0.0/16
solfeo-production_application  172.21.0.0/16
solfeo-production_telegram     172.22.0.0/16
solfeo-production_avatars      172.23.0.0/16
```

`10.20.0.0/24` ранее проверялась как свободная среди Docker routes. Перепроверь перед созданием сети.

### 2.1. Сначала выполни read-only аудит

Собери результаты:

```bash
hostnamectl
uname -a
cat /etc/os-release
lscpu
free -h
df -hT
lsblk -o NAME,SIZE,FSTYPE,UUID,MOUNTPOINTS,MODEL
findmnt
docker version
docker compose version
docker ps --format 'table {{.Names}}\t{{.Image}}\t{{.Status}}\t{{.Ports}}'
docker network ls
docker network inspect $(docker network ls -q)
sudo ufw status verbose
sudo iptables -S
sudo iptables -S DOCKER-USER
sudo iptables -t nat -S
sudo sysctl net.ipv4.ip_forward
sudo systemctl list-units '*strongswan*' --no-pager
sudo swanctl --list-conns
sudo ss -lntup
```

Не выводи в отчёт пароли, токены, private keys, PSK и содержимое `.env`.

### 2.2. Storage gate — обязательная остановка при проблеме

100 GB отдельного хранилища были выбраны, но его реальный device, filesystem и mount point ещё не подтверждены.

1. Найди устройство через `lsblk`, `blkid`, `findmnt`.
2. Определи, смонтировано ли оно.
3. Не форматируй, не repartition и не удаляй данные автоматически.
4. Не используй root filesystem с 9.9 GB свободного места для видеозаписей.
5. Если 100 GB volume не подключён или его назначение неоднозначно — остановись и попроси человека подключить/идентифицировать диск.
6. После подтверждения используй отдельный mount point, например `/mnt/cctv-storage`.
7. Записи Frigate должны находиться в `/mnt/cctv-storage/frigate`.
8. Конфигурация и SQLite DB Frigate могут находиться в Git working directory на root disk; видео — только на отдельном volume.

Не создавай `/mnt/cctv-storage` на root filesystem и не считай существование каталога доказательством, что volume смонтирован. Перед запуском проверяй `findmnt -T /mnt/cctv-storage`.

---

## 3. Сеть и VPN

### 3.1. Адреса

| Назначение | Значение |
|---|---|
| VPS public IPv4 | `204.168.164.33` |
| VPS IKE ID | `nvr.miveralta.ru` |
| Keenetic IKE ID | `istobensk-gateway` |
| Keenetic camera LAN | `192.168.50.0/24` |
| Docker network | `10.20.0.0/24` |
| Frigate container | `10.20.0.10` |

Камеры планируются на адресах:

```text
192.168.50.101
192.168.50.102
192.168.50.103
192.168.50.104
```

Это предложенная адресация: сверь её с фактической настройкой Keenetic/камер до записи в `config.yml`.

### 3.2. strongSwan

На VPS уже установлен strongSwan 6.0.1. Не переустанавливай его и не заменяй текущий способ управления.

Ранее проверено:
- `/etc/swanctl/swanctl.conf` включает `conf.d/*.conf`;
- каталог `/etc/swanctl/conf.d/` был пуст;
- доступны AES-CBC, HMAC-SHA2-256, PRF-HMAC-SHA2-256 и MODP-2048.

Создай отдельный файл для CCTV, не переписывая основной `swanctl.conf`. В GitHub положи шаблон без секрета, например:

```text
deploy/strongswan/istobensk.conf.example
```

Пример connection template:

```ini
connections {
    istobensk {
        version = 2
        local_addrs = 204.168.164.33
        remote_addrs = %any
        proposals = aes256-sha256-modp2048

        local {
            auth = psk
            id = nvr.miveralta.ru
        }

        remote {
            auth = psk
            id = istobensk-gateway
        }

        children {
            cameras {
                local_ts = 10.20.0.0/24
                remote_ts = 192.168.50.0/24
                esp_proposals = aes256-sha256-modp2048
                dpd_action = clear
            }
        }

        dpd_delay = 30s
    }
}
```

Секреты должны находиться в отдельном root-only файле вне Git, например `/etc/swanctl/conf.d/istobensk-secrets.conf`, с правами `0600`:

```ini
secrets {
    ike-istobensk {
        id-1 = nvr.miveralta.ru
        id-2 = istobensk-gateway
        secret = "ВСТАВИТЬ_РЕАЛЬНЫЙ_PSK_ЛОКАЛЬНО"
    }
}
```

Не вставляй реальный PSK в команды, логи, Git, Markdown, `.env.example` или отчёт Claude Code.

До применения проверь текущую версию `swanctl` и синтаксис файла. Затем:

```bash
sudo swanctl --load-conns
sudo swanctl --load-creds
sudo swanctl --list-conns
sudo swanctl --list-sas
```

Не удаляй и не перезагружай другие VPN connections.

### 3.3. Forwarding IPsec ↔ Docker

Это критичная часть развёртывания. Установленная IPsec SA ещё не означает, что контейнер Frigate сможет обращаться к камерам.

Требуется обеспечить двустороннюю маршрутизацию:

```text
Frigate 10.20.0.10
    ⇄ IPsec policy
192.168.50.0/24
```

Проверь:
- `net.ipv4.ip_forward=1`;
- routes и XFRM policies;
- `iptables`/`nftables` backend;
- UFW routed policy;
- `DOCKER-USER`;
- Docker bridge для `10.20.0.0/24`.

Существующие настройки firewall защищают другие приложения. Не очищай таблицы, не отключай UFW и не меняй `FORWARD` policy глобально.

Разрешения должны быть максимально узкими:
- source/destination только между `192.168.50.0/24` и Frigate Docker subnet;
- только трафик, прошедший через IPsec policy;
- не открывать доступ из camera LAN к остальным Docker networks;
- не включать NAT/masquerade для трафика между `10.20.0.0/24` и `192.168.50.0/24`.

Если точные правила нельзя безопасно вывести из текущего состояния firewall, остановись, подготовь diff/предложение и запроси подтверждение. Не применяй догадочные `iptables -F`, `ufw disable`, `iptables -P FORWARD ACCEPT`.

---

## 4. GitHub repository: всё воспроизводимое хранить в Git

Предлагаемая структура:

```text
miveralta-cctv/
├── README.md
├── compose.yaml
├── .env.example
├── .gitignore
├── config/
│   └── config.yml
├── deploy/
│   ├── nginx/
│   │   └── frigate.conf.example
│   └── strongswan/
│       └── istobensk.conf.example
├── scripts/
│   ├── preflight.sh
│   └── verify.sh
└── docs/
    ├── 01-router-setup-istobensk.md
    └── 02-frigate-deployment-claude-code.md
```

Если пользовательские документы хранятся в другом месте, не дублируй их без необходимости. Не добавляй backend/frontend/worker каталоги.

### 4.1. `.gitignore`

Обязательно исключить:

```gitignore
.env
.env.*
!.env.example
*.secret
secrets/
**/secrets/
config/frigate.db
config/frigate.db-shm
config/frigate.db-wal
storage/
recordings/
exports/
*.log
```

Не коммитить:
- `.env`;
- PSK;
- RTSP passwords;
- Frigate user passwords;
- сертификаты с private keys;
- runtime SQLite DB;
- записи и snapshots.

### 4.2. `.env.example`

```dotenv
FRIGATE_IMAGE=ghcr.io/blakeblackshear/frigate:0.18.3
TZ=UTC

FRIGATE_MEDIA_DIR=/mnt/cctv-storage/frigate

CAMERA_PASSWORD=CHANGE_ME
```

Создай локальный `.env` на VPS с реальным паролем. Убедись, что он не попадает в Git.

Frigate stable на момент подготовки этого документа — `0.18.3`. Используй фиксированный тег `0.18.3`, а не `stable`, чтобы обновления не происходили незаметно. Перед фактическим pull повторно проверь официальную страницу Updating и release notes. Обновления — только вручную после проверки.

---

## 5. Docker Compose

Создай `compose.yaml`. Это целевой шаблон; адаптируй только после проверки фактического reverse proxy и storage.

```yaml
services:
  frigate:
    container_name: frigate
    image: ${FRIGATE_IMAGE}
    restart: unless-stopped
    stop_grace_period: 30s
    shm_size: "512mb"

    environment:
      TZ: ${TZ:-UTC}
      FRIGATE_RTSP_PASSWORD: ${CAMERA_PASSWORD}

    volumes:
      - /etc/localtime:/etc/localtime:ro
      - ./config:/config
      - ${FRIGATE_MEDIA_DIR}:/media/frigate
      - type: tmpfs
        target: /tmp/cache
        tmpfs:
          size: 536870912

    # Публиковать только после выяснения способа работы существующего proxy.
    # Для host Nginx можно использовать:
    # ports:
    #   - "127.0.0.1:8971:8971"
    #
    # Для containerized proxy — подключить proxy к этой сети
    # только после анализа его Compose и согласования изменений.
    expose:
      - "8971"

    networks:
      cctv:
        ipv4_address: 10.20.0.10

networks:
  cctv:
    name: cctv-network
    driver: bridge
    ipam:
      config:
        - subnet: 10.20.0.0/24
```

Требования:
- Не использовать `privileged: true`, если нет подтверждённой необходимости.
- Не публиковать порты `5000`, `8554`, `1984`, `8555`.
- Не подключать Frigate к чужим Docker networks без причины.
- Не менять Docker daemon config и Docker data-root.
- Не использовать `network_mode: host`.
- Не публиковать камерам/Frigate лишние host ports.

Если reverse proxy контейнеризирован, сначала изучи его Compose, сети и конфигурацию. Не редактируй существующий proxy stack без согласования. Подготовь минимальный diff и покажи пользователю, если для подключения потребуется изменение его сетей.

---

## 6. Frigate configuration

Создай `config/config.yml`.

### 6.1. Целевая конфигурация

- Motion detection: Frigate.
- Object detection/AI: выключен.
- Main stream: роль `record`.
- Substream: роль `detect` для декодирования и motion detection с меньшей нагрузкой.
- Continuous recording: выключена.
- Motion recording retention: 7 дней как первоначальная настройка.
- Snapshots объектов: выключены, так как object detection не используется.
- MQTT: выключен.
- Временная зона сервера/контейнера: UTC.

Пример:

```yaml
mqtt:
  enabled: false

tls:
  enabled: false

record:
  enabled: true
  continuous:
    days: 0
  motion:
    days: 7

snapshots:
  enabled: false

cameras:
  camera_1:
    enabled: true
    ffmpeg:
      inputs:
        - path: "rtsp://frigate:{FRIGATE_RTSP_PASSWORD}@192.168.50.101:554/cam/realmonitor?channel=1&subtype=0"
          roles:
            - record
        - path: "rtsp://frigate:{FRIGATE_RTSP_PASSWORD}@192.168.50.101:554/cam/realmonitor?channel=1&subtype=1"
          roles:
            - detect
    detect:
      enabled: false
      width: 640
      height: 360
      fps: 5
    motion:
      enabled: true

  camera_2:
    enabled: true
    ffmpeg:
      inputs:
        - path: "rtsp://frigate:{FRIGATE_RTSP_PASSWORD}@192.168.50.102:554/cam/realmonitor?channel=1&subtype=0"
          roles:
            - record
        - path: "rtsp://frigate:{FRIGATE_RTSP_PASSWORD}@192.168.50.102:554/cam/realmonitor?channel=1&subtype=1"
          roles:
            - detect
    detect:
      enabled: false
      width: 640
      height: 360
      fps: 5
    motion:
      enabled: true

  camera_3:
    enabled: true
    ffmpeg:
      inputs:
        - path: "rtsp://frigate:{FRIGATE_RTSP_PASSWORD}@192.168.50.103:554/cam/realmonitor?channel=1&subtype=0"
          roles:
            - record
        - path: "rtsp://frigate:{FRIGATE_RTSP_PASSWORD}@192.168.50.103:554/cam/realmonitor?channel=1&subtype=1"
          roles:
            - detect
    detect:
      enabled: false
      width: 640
      height: 360
      fps: 5
    motion:
      enabled: true

  camera_4:
    enabled: true
    ffmpeg:
      inputs:
        - path: "rtsp://frigate:{FRIGATE_RTSP_PASSWORD}@192.168.50.104:554/cam/realmonitor?channel=1&subtype=0"
          roles:
            - record
        - path: "rtsp://frigate:{FRIGATE_RTSP_PASSWORD}@192.168.50.104:554/cam/realmonitor?channel=1&subtype=1"
          roles:
            - detect
    detect:
      enabled: false
      width: 640
      height: 360
      fps: 5
    motion:
      enabled: true
```

**Не считать эту конфигурацию проверенной на конкретной прошивке камеры.** До применения:
1. Проверь RTSP URL main/substream на одной Dahua.
2. Проверь, что Frigate config schema версии `0.18.3` принимает параметры.
3. Проверь, что `detect.enabled: false` оставляет motion detection активным в установленной версии.
4. Проверь, что main stream записывается, а substream используется для motion detection.
5. Только после этого добавляй остальные три камеры.

В примере используется документированный Frigate placeholder `{FRIGATE_RTSP_PASSWORD}`. На всех камерах создай RTSP-пользователя с именем `frigate` и одним общим паролем, который задаётся только в локальном `.env`. Не записывай пароль в `config.yml`.

### 6.2. Важное различие: motion recording и pre/post capture

Ранее в проекте обсуждались 5 секунд pre-record и 10 секунд post-record. В Frigate параметры `pre_capture`/`post_capture` относятся к Review alerts/detections, а не являются универсальной настройкой вокруг любого motion-only сегмента.

В выбранном упрощённом варианте object detection выключен. Поэтому:
- не обещай точные 5 секунд до и 10 секунд после любого движения;
- не добавляй фиктивные Review events;
- сначала проверь реальное поведение motion recording на тестовом фрагменте;
- если точные pre/post границы окажутся обязательными, отдельно обсуди изменение режима (это не должно незаметно включать object detection).

### 6.3. Motion tuning

После запуска:
1. Открой Debug view каждой камеры.
2. Проверь motion boxes.
3. Отрегулируй threshold/contour area индивидуально.
4. Маскируй только постоянно движущиеся или неинтересные области (например, timestamp overlay или ветви за пределами полезной зоны).
5. Не применяй одну и ту же маску ко всем камерам без проверки.

Не настраивай SMD Plus Dahua как источник motion для MVP: motion detection выполняет Frigate.

---

## 7. Настройки Dahua, которые выполняет человек

Claude Code не должен пытаться управлять web-интерфейсом камер или угадывать их текущие настройки.

Рекомендуемая исходная конфигурация для тестирования канала около 20 Mbps:

| Параметр | Main stream | Substream |
|---|---|---|
| Codec | H.265 | H.264 |
| Resolution | 2688×1520 (4MP) | 640×360 или ближайшее доступное |
| FPS | 10–15 | 5 |
| Bitrate mode | VBR | CBR/VBR |
| Начальная цель по bitrate | около 1.5 Mbps, max около 2 Mbps | 256–512 Kbps |
| Audio | выключить, если не нужен | выключить |

Это стартовые значения для измерения, а не гарантия качества/нагрузки. Уменьшай bitrate/FPS только после просмотра картинки ночью и днём. Четыре main streams постоянно передаются через VPN, даже если Frigate сохраняет только motion segments. Motion-only recording не означает motion-only network traffic.

Камера поддерживает H.264/H.265, 4MP и два потока; H.265 экономнее по битрейту, но браузерная совместимость зависит от устройства/кодека. Проверь воспроизведение на используемых телефонах и компьютерах.

---

## 8. Reverse proxy, HTTPS и доступ пользователей

### 8.1. Обязательные требования

- Frigate UI доступен через HTTPS.
- Встроенная авторизация Frigate включена.
- Использовать authenticated port `8971`.
- Port `5000` (unauthenticated API/UI) не публиковать.
- RTSP restream `8554`, go2rtc UI `1984` не публиковать.
- WebRTC `8555/tcp` и `8555/udp` не публиковать в интернет.
- Live View должен использовать MSE через HTTPS/WebSocket reverse proxy. Проверить реальную работу MSE после настройки proxy.
- Reverse proxy должен передавать WebSocket `Upgrade` и `Connection` headers.

Frigate должен быть настроен на работу за TLS-terminating reverse proxy (`tls.enabled: false` внутри Frigate), если TLS завершается на существующем Nginx.

### 8.2. Reverse proxy — только после аудита

Сначала выясни:
- Nginx запущен на host или в Docker;
- какой Compose project его обслуживает;
- как подключаются существующие сайты;
- где хранятся сертификаты;
- какие порты уже заняты;
- используется ли домен `nvr.miveralta.ru`.

Не создавай второй Nginx/Certbot и не заменяй существующий proxy.

Планируемый URL:

```text
https://nvr.miveralta.ru
```

Проверь DNS A record:

```text
nvr.miveralta.ru -> 204.168.164.33
```

Если DNS не настроен, попроси человека добавить запись у DNS-провайдера.

Если proxy — host Nginx, можно использовать upstream `http://127.0.0.1:8971` и привязать Frigate port к loopback. Если proxy — Docker container, не применяй host-loopback схему: подготовь минимальный вариант подключения proxy к `cctv-network` или другой безопасный вариант, но сначала покажи diff пользователю.

Пример Nginx location (не вставлять вслепую в существующий конфиг):

```nginx
location / {
    proxy_pass http://127.0.0.1:8971;
    proxy_http_version 1.1;

    proxy_set_header Host $host;
    proxy_set_header X-Real-IP $remote_addr;
    proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
    proxy_set_header X-Forwarded-Proto $scheme;

    proxy_set_header Upgrade $http_upgrade;
    proxy_set_header Connection "upgrade";

    proxy_read_timeout 3600s;
    proxy_send_timeout 3600s;
}
```

После изменения:
- проверить `nginx -t`;
- перечитать конфигурацию без перезапуска других приложений, если это возможно;
- проверить HTTPS и WebSocket;
- убедиться, что `8971` не открыт в публичный интернет напрямую.

### 8.3. Пользователи

При первом запуске Frigate генерирует пользователя `admin` и временный пароль, который виден в логах контейнера.

1. Получить пароль локально на VPS.
2. Войти в Frigate.
3. Сразу заменить пароль администратора.
4. Создать необходимые пользовательские аккаунты через Settings → Users.
5. Проверить роли и права в установленной версии Frigate.

Не передавать пароль через GitHub и не сохранять его в этом документе.

---

## 9. Хранение записей и ёмкость

- Видео хранится на отдельном 100 GB volume.
- Путь на host: `/mnt/cctv-storage/frigate`.
- Путь внутри контейнера: `/media/frigate`.
- Continuous recording выключен.
- Motion recording retention изначально 7 дней.
- S3 не используется.
- Отдельный uploader/worker не создаётся.

**7 дней — целевой срок хранения, а не гарантия, что 100 GB хватит при любой активности.** Фактический объём зависит от битрейта и доли времени с движением. После 3–7 дней реальной эксплуатации проверь `du`, `df` и Frigate storage metrics. Если объём растёт слишком быстро, уменьши retention или битрейт камер.

Не монтировать S3 как файловую систему для записи Frigate. Не добавлять автоматическое удаление файлов собственными скриптами: retention должен управляться Frigate.

---

## 10. Развёртывание: порядок выполнения

### Этап A — аудит и план

1. Выполнить read-only аудит из раздела 2.
2. Проверить наличие/монтаж 100 GB volume.
3. Проверить Docker network overlap.
4. Проверить Nginx и занятые порты.
5. Проверить существующий strongSwan и include `conf.d/*.conf`.
6. Составить краткий план изменений.
7. Если требуется изменение firewall/reverse proxy с риском для существующих сервисов — остановиться и запросить подтверждение.

### Этап B — GitHub config

1. Создать структуру репозитория.
2. Добавить `compose.yaml`.
3. Добавить `config/config.yml`.
4. Добавить `.env.example` и `.gitignore`.
5. Добавить strongSwan template без секретов.
6. Добавить Nginx example.
7. Добавить README с командами установки/обновления/проверки.
8. Проверить, что секреты и runtime данные исключены из Git.

### Этап C — VPN

1. Создать strongSwan drop-in.
2. Добавить PSK локально в root-only file.
3. Проверить синтаксис.
4. Загрузить connection/credentials.
5. Проверить IKE SA и CHILD SA.
6. Проверить traffic selectors.
7. Настроить узкий forwarding до Frigate container.
8. Не менять существующие правила firewall глобально.

### Этап D — Frigate

1. Подтвердить mount 100 GB volume.
2. Создать директории конфигурации и записи.
3. Создать локальный `.env`.
4. Проверить `compose config` (не выводить секреты в публичный лог).
5. Создать `cctv-network` с `10.20.0.0/24`.
6. Запустить Frigate.
7. Получить первый admin password локально.
8. Подключить одну камеру и проверить оба потока.
9. Подключить оставшиеся камеры.
10. Настроить motion detection masks/tuning.

### Этап E — HTTPS и проверка

1. Интегрировать существующий reverse proxy после аудита.
2. Настроить HTTPS на `nvr.miveralta.ru`.
3. Проверить встроенную авторизацию.
4. Проверить WebSocket.
5. Проверить MSE live view без публикации `8555`.
6. Проверить archive playback.
7. Проверить, что порты 5000/8554/1984/8555 не открыты наружу.

### Этап F — перезагрузка и восстановление

1. Проверить `restart: unless-stopped`.
2. Проверить автозапуск после Docker daemon restart.
3. После согласования провести контролируемую перезагрузку VPS.
4. Убедиться, что VPN и Frigate возвращаются.
5. Убедиться, что все камеры автоматически reconnect.
6. Не запускать автоматический microSD Recovery: такой компонент исключён.

---

## 11. Скрипты в GitHub

### `scripts/preflight.sh`

Скрипт должен быть read-only и проверять:
- Debian version;
- Docker/Compose availability;
- свободную RAM и место;
- mount point для media;
- доступность `10.20.0.0/24`;
- наличие `nvr.miveralta.ru` DNS;
- наличие ожидаемых config files;
- состояние strongSwan;
- доступность необходимых портов.

Скрипт не должен:
- форматировать диски;
- менять firewall;
- устанавливать пакеты;
- перезапускать контейнеры;
- менять IPsec;
- менять Nginx.

### `scripts/verify.sh`

Проверяет:
- Frigate container running;
- Frigate authenticated endpoint доступен локально;
- четыре camera streams доступны;
- записи создаются на отдельном volume;
- нет постоянных FFmpeg errors;
- VPN SA существует;
- свободное место не ниже согласованного минимального порога.

Скрипт не должен печатать пароли и RTSP URL с credentials.

---

## 12. Приёмочные тесты

### Камеры и видео

- [ ] Frigate показывает 4 камеры.
- [ ] Live view каждой камеры работает.
- [ ] Main stream используется для записи.
- [ ] Substream используется для motion processing.
- [ ] Motion detection работает без object detection.
- [ ] Непрерывная запись выключена.
- [ ] Запись движения создаётся и открывается в History.
- [ ] Ночная картинка проверена.
- [ ] Нет постоянных FFmpeg reconnect/errors.

### Сеть и безопасность

- [ ] Frigate подключается к камерам только через VPN.
- [ ] IKEv2 и CHILD SA поднимаются автоматически.
- [ ] При обрыве WAN туннель восстанавливается.
- [ ] RTSP/HTTP/ONVIF камер не доступны из публичного интернета.
- [ ] Frigate доступен через HTTPS.
- [ ] Frigate auth включена.
- [ ] Порты 5000, 8554, 1984, 8555 не опубликованы.
- [ ] WebSocket и MSE работают через reverse proxy.

### Хранилище и ресурсы

- [ ] Записи находятся на 100 GB volume, а не root disk.
- [ ] Root disk не заполняется видео.
- [ ] Retention motion recording работает.
- [ ] RAM/CPU/диск проверены при четырёх активных потоках.
- [ ] Примерная скорость передачи через VPN измерена.
- [ ] 7-дневная retention пересмотрена после реального измерения объёма.

### Эксплуатация

- [ ] Frigate автоматически стартует после reboot.
- [ ] Камеры reconnect после VPN outage.
- [ ] Пользователь admin сменил первоначальный пароль.
- [ ] Пользователи созданы средствами Frigate UI.
- [ ] Обновление Frigate выполняется вручную по README.

---

## 13. Ограничения, которые нужно явно зафиксировать

1. Motion-only recording не означает, что сеть передаёт видео только при движении: Frigate постоянно получает RTSP-потоки для live view и обработки motion.
2. Потеря VPS может привести к потере локальных записей, которые не попали на отдельный носитель. В этой упрощённой архитектуре отдельного локального NVR/NAS и S3 uploader нет.
3. Камеры продолжают циклическую запись на microSD, но Frigate не забирает автоматически пропущенные фрагменты после восстановления VPN.
4. При длительном отсутствии VPN старые записи microSD могут быть перезаписаны.
5. Не обещать точные 5 секунд pre-record и 10 секунд post-record для каждого motion event без отдельного теста: настройки Frigate pre/post capture относятся к Review items.
6. Frigate не является заменой полноценному резервному копированию видеозаписей.

---

## 14. Официальная документация

- Installation: https://docs.frigate.video/frigate/installation/
- Getting started: https://docs.frigate.video/guides/getting_started/
- Configuration: https://docs.frigate.video/configuration/config/
- Recording: https://docs.frigate.video/configuration/record/
- Motion detection: https://docs.frigate.video/configuration/motion_detection/
- Camera setup: https://docs.frigate.video/frigate/camera_setup/
- Live view: https://docs.frigate.video/configuration/live/
- go2rtc: https://docs.frigate.video/configuration/go2rtc/
- Authentication: https://docs.frigate.video/configuration/authentication/
- Reverse proxy: https://docs.frigate.video/guides/reverse_proxy/
- Network requirements: https://docs.frigate.video/frigate/network_requirements/
- Updating: https://docs.frigate.video/frigate/updating/
- Dahua IPC-HFW2441S-S: https://www.dahuasecurity.com/es/products/network-products/network-cameras/wizsense-2-series/ir/ipc-hfw2441s-s
- strongSwan swanctl.conf: https://docs.strongswan.org/docs/latest/swanctl/swanctlConf.html

---

## 15. Инструкция Claude Code по стилю работы

Работай итеративно. Не пытайся выполнить всё одним скриптом.

Для каждого этапа:
1. Сначала прочитай существующие файлы и проверь состояние сервера.
2. Объясни, какие изменения планируешь.
3. Не меняй существующие приложения, сети, firewall или reverse proxy без необходимости.
4. Покажи diff конфигураций перед применением.
5. Применяй изменения маленькими шагами.
6. После каждого шага запускай соответствующую проверку.
7. При неоднозначности или риске потери доступа остановись и спроси человека.
8. Не показывай секреты в выводе.
9. Не делай автоматических обновлений.
10. В конце обнови README и выдай отчёт: что создано, что изменено, какие тесты пройдены и какие действия остались человеку.

**Приоритет — простая, надёжная установка Frigate, а не создание новой платформы.**
