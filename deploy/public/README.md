# Гостевой доступ в MakeCloud

[Доска](https://46.17.250.57/) · [Grafana](https://46.17.250.57/monitoring) · [Версия API](https://46.17.250.57/api/version) · [Логин и пароль](../../README.md)

На управляющей ВМ `potok-control` работает [Caddy](edge.yaml). Он перенаправляет HTTP на HTTPS, автоматически продлевает сертификат для IP и проверяет гостевой логин через HTTP Basic. Гостевая пара опубликована для демонстрации.

| Маршрут | Что получает посетитель |
| --- | --- |
| `/` и `/api/board` | Доску с 12 примерами из [seed.json](../../backend/seed.json). [Интерфейс](../../frontend/public/app.js) сохраняет правки в браузере. Рабочая БД остаётся без изменений. |
| `/api/version` | Тег версии, которую обслуживает API в K3s. |
| `/monitoring` | Один [дашборд Grafana](../monitoring/README.md) с реальными метриками двух ВМ. Доступны только сохранённые запросы 10 панелей. |

[Правила Caddy](Caddyfile) закрывают операции записи в API, административный интерфейс Grafana и произвольные запросы к Prometheus. После перезапуска Grafana [share.sh](share.sh) восстанавливает внешний дашборд.

## Повторная установка и проверка

При создании ВМ включите [`public_web`](../../infra/makecloud/create/variables.tf) для TCP 80 и 443. Установите [приложение и мониторинг](../../docs/deploy-makecloud.md). В корне проекта задайте `PUBLIC_IP` с публичным IPv4 управляющей ВМ и `CHROME_PATH` с путём к Chrome.

```bash
POTOK_PROFILE=makecloud ./deploy/public/install.sh "$PUBLIC_IP"
npm ci --prefix scripts --ignore-scripts
CHROME_PATH="$CHROME_PATH" node scripts/check-public.cjs "https://$PUBLIC_IP"
```

[Установщик](install.sh) применяет [Kustomize](kustomization.yaml) поверх базового мониторинга. После изменений мониторинга повторите установку этим же способом.

[Браузерный тест](../../scripts/check-public.cjs) проверяет вход, изоляцию гостевых изменений, закрытые маршруты и загрузку всех панелей. Этот тест завершает [успешный запуск CI/CD](https://github.com/Ja1rman/task-tracker/actions/runs/52755532090).
