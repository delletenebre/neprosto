# Веб-версия NeProSto на сервере

GitHub Actions упаковывает файлы из релизного веб-ZIP в образ с Caddy для Linux x86-64 и ARM64. Сервер каждые две минуты проверяет образ в GitHub Container Registry (GHCR) по исходящему HTTPS. VPN нужен администратору для первоначальной настройки. Сертификатом и публичным доменом управляет внешний reverse proxy.

## 1. Опубликуйте первый образ

На рабочем компьютере убедитесь, что изменения в `.github/workflows/release.yml` и `deploy/web` попали в коммит для релиза. Из корня репозитория отправьте коммит и новый тег. Подставьте свой номер релиза вместо примера.

```sh
VERSION=v26.12.1
git push origin main
git tag "$VERSION"
git push origin "$VERSION"
```

Откройте **GitHub → репозиторий neprosto → Actions → Release**. Дождитесь успешного завершения **Publish GitHub Release and web image** и **Update stable web image**. В **Packages → neprosto-web** появятся теги версии и `stable`. Тег вида `v26.12.2-beta.1` публикует образ для тестирования. Для Git-тегов с метаданными Docker-тег заменяет `+` на `_`, например `v1.2.3_1`.

Workflow использует встроенный `GITHUB_TOKEN` с правом `packages: write`. При первой публикации GHCR создаёт пакет с видимостью **Private**. Его можно оставить приватным и выдать серверу доступ на чтение на шаге 4. Публичный образ можно скачивать анонимно. [Доступ к GHCR](https://docs.github.com/en/packages/working-with-a-github-packages-registry/working-with-the-container-registry)

## 2. Передайте конфигурацию через VPN

Подключите VPN. В терминале рабочего компьютера откройте корень репозитория. Вместо `admin@10.0.0.5` укажите свой SSH-адрес. Если в SSH настроен алиас, можно указать его.

```sh
SERVER=admin@10.0.0.5
ssh "$SERVER" 'mkdir -p ~/neprosto-setup'
scp deploy/web/compose.yaml deploy/web/neprosto-web.service deploy/web/neprosto-web.timer "${SERVER}:neprosto-setup/"
ssh "$SERVER"
```

Дальше выполняйте команды **на сервере**. Инструкция рассчитана на Linux с systemd и системным Docker Engine с плагином Compose. Проверьте установку. Для Ubuntu и Debian доступны инструкции Docker. [Ubuntu](https://docs.docker.com/engine/install/ubuntu/) · [Debian](https://docs.docker.com/engine/install/debian/)

```sh
sudo docker info --format '{{.ServerVersion}}'
sudo docker compose version
command -v docker
```

В systemd-сервисе указан `/usr/bin/docker`. Если команда показала другой путь, укажите его в строке `ExecStart` файла `~/neprosto-setup/neprosto-web.service` перед копированием.

```sh
sudo install -d -m 0755 /opt/neprosto-web
sudo install -m 0644 ~/neprosto-setup/compose.yaml /opt/neprosto-web/
sudo install -m 0644 ~/neprosto-setup/neprosto-web.service ~/neprosto-setup/neprosto-web.timer /etc/systemd/system/
cd /opt/neprosto-web
```

## 3. Выберите свой порт и адрес

Откройте `sudoedit /opt/neprosto-web/.env`. Вставьте три строки и замените `8095` на свободный порт. Переменная `WEB_BIND` задаёт IP **сервера с NeProSto**, на котором Docker принимает соединения.

```dotenv
WEB_PORT=8095
WEB_BIND=127.0.0.1
WEB_VERSION=stable
```

| Где работает внешний прокси | Что указать |
| --- | --- |
| На этом же сервере как системный сервис | Оставьте `WEB_BIND=127.0.0.1`. В прокси укажите upstream `http://127.0.0.1:8095`. |
| На другой машине | Укажите в `WEB_BIND` приватный IP сервера с NeProSto, доступный прокси. В прокси укажите `http://ПРИВАТНЫЙ_IP:8095`. На сетевом экране разрешите соединения на этот порт от прокси. |
| В отдельном Docker-контейнере на этом же сервере | Подключите NeProSto к существующей Docker-сети прокси, как показано ниже. Upstream внутри этой сети — `http://neprosto-web:80`. Выбранный порт `8095` остаётся доступен для проверки с хоста. |

Только для варианта с прокси в Docker создайте рядом с `compose.yaml` файл `compose.override.yaml`. Замените `proxy-network` на фактическое имя Docker-сети, к которой уже подключён прокси. Узнать имя можно командой `sudo docker inspect ИМЯ_КОНТЕЙНЕРА_ПРОКСИ --format '{{json .NetworkSettings.Networks}}'`.

```yaml
services:
  neprosto-web:
    networks: [proxy]

networks:
  proxy:
    external: true
    name: proxy-network
```

## 4. Запустите сайт и проверьте его

Если образ приватный, создайте в GitHub **Settings → Developer settings → Personal access tokens → Tokens (classic)** токен с правом `read:packages`. Пользователь GitHub должен иметь доступ на чтение к пакету. Затем выполните команду ниже и введите токен при запросе пароля. Сервис systemd работает от root, поэтому используйте `sudo -H`. Для публичного пакета сразу переходите к запуску. [Авторизация в GHCR](https://docs.github.com/en/packages/working-with-a-github-packages-registry/working-with-the-container-registry)

```sh
sudo -H docker login ghcr.io -u ВАШ_ЛОГИН_GITHUB
```

```sh
cd /opt/neprosto-web
sudo docker compose config --quiet
sudo systemctl daemon-reload
sudo systemctl start neprosto-web.service
sudo docker compose ps
```

Выполните на сервере две проверки, подставив IP и порт из `.env`. Главная страница должна вернуть `200 OK`, а WebAssembly — ещё и `Content-Type: application/wasm`.

```sh
curl -fsSI http://127.0.0.1:8095/
curl -fsSI http://127.0.0.1:8095/main.dart.wasm
```

В панели внешнего прокси привяжите домен сайта к HTTP-адресу из таблицы, включите HTTPS для домена и откройте `https://ВАШ_ДОМЕН/`. Релиз рассчитан на размещение в корне домена. Внутри контейнера Caddy раздаёт статику по HTTP на порту 80.

## 5. Включите автообновление

```sh
sudo systemctl enable --now neprosto-web.timer
systemctl list-timers neprosto-web.timer
```

Для следующего выпуска отправьте новый Git-тег с рабочего компьютера, как в шаге 1. Когда образ получит тег `stable`, очередной запуск таймера скачает его и обновит контейнер. При ошибке скачивания текущий контейнер продолжит работать. Для диагностики или обновления сразу выполните команды на сервере.

```sh
sudo journalctl -u neprosto-web.service -n 40 --no-pager
sudo systemctl start neprosto-web.service
```

## Как сменить порт или откатить версию

- **Смена порта.** Измените `WEB_PORT` в `/opt/neprosto-web/.env`, выполните `sudo systemctl start neprosto-web.service` и исправьте порт upstream, если прокси подключается через хост.
- **Откат.** В том же файле задайте `WEB_VERSION` равным ранее опубликованному тегу из **Packages → neprosto-web**, затем выполните `sudo systemctl start neprosto-web.service`. Таймер будет использовать выбранную версию. Чтобы снова получать обновления, верните `WEB_VERSION=stable` и запустите сервис.
