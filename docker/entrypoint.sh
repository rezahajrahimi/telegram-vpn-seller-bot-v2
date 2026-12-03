#!/bin/sh
set -e

cd /var/www/html

if [ ! -f .env ]; then
  cp .env.example .env
fi

if ! grep -q '^APP_KEY=base64:' .env 2>/dev/null; then
  php artisan key:generate --force || true
fi

chown -R www-data:www-data storage bootstrap/cache 2>/dev/null || true
chmod -R 775 storage bootstrap/cache 2>/dev/null || true

php artisan migrate --force || true

# Prefer clear caches in local docker so volume mounts stay writable.
php artisan config:clear || true
php artisan route:clear || true
php artisan view:clear || true

exec "$@"
