# Веб-версия NeProSto через Docker Compose

На сервер нужен один файл проекта — `compose.yaml`. В нём два сервиса. Caddy раздаёт веб-релиз по HTTP на выбранном порту. Watchtower каждые две минуты проверяет тег образа сайта и обновляет контейнер при появлении нового образа. HTTPS обслуживает внешний reverse proxy.

## 1. Опубликуйте образ в GitHub

С рабочего компьютера отправьте новый Git-тег на коммите с нужной версией, например `git tag v26.12.1` и `git push origin v26.12.1`. В **Actions → Release** дождитесь завершения **Update stable web image**. Для первого запуска уже опубликованного образа этот шаг можно пропустить. GitHub Actions публикует `ghcr.io/delletenebre/neprosto-web:stable` для Linux x86-64 и ARM64. Бета-релизы доступны по отдельным версионным тегам.

## 2. Сохраните Compose на сервере

Подключитесь к серверу через VPN. Понадобится Docker Engine с командой `docker compose`.

```sh
sudo mkdir -p /opt/neprosto-web
cd /opt/neprosto-web
sudoedit compose.yaml
```

Вставьте файл проекта целиком и сохраните. [Содержимое compose.yaml](compose.yaml)

В разделе `ports` замените число `8095` на свободный порт. Ранее заданные в `.env` значения `WEB_PORT`, `WEB_BIND` и `WEB_VERSION` имеют приоритет над значениями в YAML. При переходе с предыдущей установки сначала отключите её таймер командой `sudo systemctl disable --now neprosto-web.timer`, если он был установлен.

| Где работает внешний прокси | Как подключить |
| --- | --- |
| На этом же сервере как системный сервис | Оставьте `127.0.0.1` и укажите в прокси upstream `http://127.0.0.1:8095` со своим портом. |
| На другой машине | Вместо `127.0.0.1` укажите приватный IP сервера с NeProSto, доступный прокси. Адрес upstream — этот же IP и выбранный порт. Разрешите доступ к порту от прокси. |
| В Docker на том же сервере | В этот же YAML добавьте существующую Docker-сеть прокси, как показано ниже. Upstream — `http://neprosto-web:80`. Опубликованный порт остаётся доступен с хоста. |

Только для последнего варианта добавьте `networks: [proxy]` внутрь существующего сервиса `neprosto-web`, на уровне `ports`. В конец файла добавьте блок ниже. Замените `proxy-network` фактическим именем сети, к которой уже подключён прокси.

```yaml
networks:
  proxy:
    external: true
    name: proxy-network
```

## 3. Запустите сайт

Выполняйте команды из `/opt/neprosto-web`. Если пакет GHCR публичный, достаточно одной команды:

```sh
sudo docker compose up -d
```

Для приватного пакета используйте логин GitHub с доступом к пакету и токен **classic** с правом `read:packages`. Введите токен при запросе пароля. Команда входа создаёт отдельный файл авторизации в `registry/`. Compose использует его для первого скачивания, а Watchtower видит тот же каталог в режиме чтения при последующих обновлениях. Команды рассчитаны на Linux-сервер с файловым хранилищем учётных данных Docker. [Авторизация в GHCR](https://docs.github.com/en/packages/working-with-a-github-packages-registry/working-with-the-container-registry) · [Авторизация Watchtower](https://watchtower.nickfedor.com/dev/advanced-features/private-registries/)

```sh
sudo install -d -m 700 registry
sudo docker --config "$PWD/registry" login ghcr.io -u ВАШ_ЛОГИН_GITHUB
sudo docker --config "$PWD/registry" compose up -d
```

Проверьте запуск. Подставьте адрес и порт, выбранные в шаге 2. Манифест сайта показывает развёрнутую версию. Заголовок `Cache-Control: no-cache` позволяет браузеру перепроверять файлы сайта после обновления.

```sh
sudo docker compose ps
sudo docker compose logs --tail 20 updater
curl -fsS http://127.0.0.1:8095/neprosto-release.json
curl -fsSI http://127.0.0.1:8095/flutter_bootstrap.js
```

Внешний прокси должен направлять запросы на upstream из таблицы и сохранять правила перепроверки кэша от Caddy. Откройте сайт по HTTPS в корне своего домена. Кнопка версии в нижнем баре предложит перезагрузку, когда новая веб-сборка уже доступна по этому адресу. Для автообновления серверу нужен исходящий HTTPS-доступ к GHCR. Watchtower имеет доступ к Docker Engine через сокет. Его фильтр выбирает помеченный контейнер сайта в этом Compose-проекте. [Выбор контейнеров Watchtower](https://watchtower.nickfedor.com/v1.24.3/getting-started/container-selection/)

## Следующие релизы, смена порта и откат

- **Выпуск.** Отправьте новый стабильный Git-тег. Watchtower скачает образ и пересоздаст сайт при очередной проверке.
- **Смена порта.** Измените порт в `compose.yaml` или в существующем `.env`. Повторите команду запуска из шага 3 и обновите upstream, если прокси обращается к порту хоста.
- **Откат.** Укажите конкретный опубликованный Docker-тег в `WEB_VERSION` или замените `stable` в строке `image` сервиса `neprosto-web`. Повторите команду запуска. Для перехода обратно на свежие релизы верните `stable`.
