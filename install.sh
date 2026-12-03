#!/bin/bash
set -uo pipefail

# Legacy installer kept in-repo for compatibility.
# Preferred: https://github.com/rezahajrahimi/powerps-core-scripts

CORE_REPO="https://github.com/rezahajrahimi/telegram-vpn-seller-bot-v2.git"
WEBAPP_REPO="https://github.com/rezahajrahimi/powerps-webapp.git"
APP_DIR="/var/www/html/laravel-app"
WEBAPP_DIR="/var/www/html/powerps-webapp"
PHP_VERSION="8.4"
SUBDOMAIN_FILE="subdomains.conf"

GREEN='\033[0;32m'
CYAN='\033[0;36m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
NC='\033[0m'

log_info() { echo -e "${GREEN}$1${NC}"; }
log_warn() { echo -e "${YELLOW}$1${NC}"; }
log_error() { echo -e "${RED}$1${NC}" >&2; }

die() {
  log_error "$1"
  exit 1
}

ensure_hosts_entry() {
  local host="$1"
  if ! grep -qE "[[:space:]]${host}([[:space:]]|$)" /etc/hosts 2>/dev/null; then
    echo "127.0.0.1 ${host}" | sudo tee -a /etc/hosts >/dev/null
  fi
}

upsert_cron() {
  local match="$1"
  local line="$2"
  local tmp
  tmp="$(mktemp)"
  crontab -l 2>/dev/null | grep -vF "${match}" >"${tmp}" || true
  echo "${line}" >>"${tmp}"
  crontab "${tmp}"
  rm -f "${tmp}"
}

remove_phpbolt() {
  log_info "Removing legacy phpBolt config (if any)..."
  sudo sed -i '/bolt\.so/d' "/etc/php/${PHP_VERSION}/apache2/php.ini" 2>/dev/null || true
  sudo sed -i '/bolt\.so/d' "/etc/php/${PHP_VERSION}/cli/php.ini" 2>/dev/null || true
  sudo sed -i '/bolt\.so/d' /etc/php/8.3/apache2/php.ini 2>/dev/null || true
  sudo sed -i '/bolt\.so/d' /etc/php/8.3/cli/php.ini 2>/dev/null || true
  sudo phpdismod -v "${PHP_VERSION}" bolt 2>/dev/null || true
  rm -f "${APP_DIR}/bolt.so" "${APP_DIR}/public/bolt.so" 2>/dev/null || true
}

ensure_mysql_db() {
  local pass="$1"
  sudo mysql -e "CREATE DATABASE IF NOT EXISTS \`${DB_NAME}\` CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;"
  sudo mysql -e "CREATE USER IF NOT EXISTS '${DB_USER}'@'localhost' IDENTIFIED BY '${pass}';" 2>/dev/null \
    || sudo mysql -e "CREATE USER '${DB_USER}'@'localhost' IDENTIFIED BY '${pass}';" 2>/dev/null \
    || true
  sudo mysql -e "ALTER USER '${DB_USER}'@'localhost' IDENTIFIED BY '${pass}';"
  sudo mysql -e "GRANT ALL PRIVILEGES ON \`${DB_NAME}\`.* TO '${DB_USER}'@'localhost'; FLUSH PRIVILEGES;"
}

run_uninstall() {
  log_info "Uninstalling configurations..."
  pkill -f artisan 2>/dev/null || true

  sudo rm -rf "${APP_DIR}"
  sudo rm -rf "${WEBAPP_DIR}"
  sudo rm -rf /var/www/html/phpmyadmin

  if [[ -n "${DB_NAME:-}" ]]; then
    sudo mysql -e "DROP DATABASE IF EXISTS \`${DB_NAME}\`;" || true
  fi
  if [[ -n "${DB_USER:-}" ]]; then
    sudo mysql -e "DROP USER IF EXISTS '${DB_USER}'@'localhost';" || true
    sudo mysql -e "FLUSH PRIVILEGES;" || true
  fi

  sudo a2dissite powerps-core powerps-webapp 2>/dev/null || true
  sudo rm -f /etc/apache2/sites-available/powerps-core.conf /etc/apache2/sites-available/powerps-webapp.conf
  sudo systemctl restart apache2 2>/dev/null || true

  local tmp
  tmp="$(mktemp)"
  crontab -l 2>/dev/null | grep -v 'laravel-app' | grep -v 'artisan' | grep -v 'powerps' >"${tmp}" || true
  crontab "${tmp}" 2>/dev/null || true
  rm -f "${tmp}"

  rm -f "${SUBDOMAIN_FILE}"
  log_info "Uninstallation complete!"
  exit 0
}

echo -e "${CYAN}==============================${NC}"
echo -e "${YELLOW}  Setting up or Updating your core and WebApp PowerPs${NC}"
echo -e "${CYAN}==============================${NC}"
echo -e "${YELLOW}Core repo: ${CORE_REPO}${NC}"
echo -e "${YELLOW}WebApp repo: ${WEBAPP_REPO}${NC}"
log_warn "Preferred installer: https://github.com/rezahajrahimi/powerps-core-scripts"

DB_NAME='powerps_db'
DB_USER='powerps_user'
DB_PASS=""

if [ -f "${SUBDOMAIN_FILE}" ]; then
  # shellcheck disable=SC1090
  source "${SUBDOMAIN_FILE}"
  echo -e "${YELLOW}Subdomains are already set. Do you want to install or uninstall?${NC}"
  select choice in "Install" "Uninstall"; do
    case "${choice}" in
      Install) break ;;
      Uninstall) run_uninstall ;;
      *) log_warn "Select 1 or 2." ;;
    esac
  done
else
  read -r -p "Enter your Core subdomain (e.g., core.domain.com): " LARAVEL_SUBDOMAIN
  read -r -p "Enter your WebApp subdomain (e.g., web.domain.com): " HTML5_SUBDOMAIN
  {
    echo "LARAVEL_SUBDOMAIN=${LARAVEL_SUBDOMAIN}"
    echo "HTML5_SUBDOMAIN=${HTML5_SUBDOMAIN}"
    echo "DB_NAME=${DB_NAME}"
    echo "DB_USER=${DB_USER}"
  } >"${SUBDOMAIN_FILE}"
fi

[[ -n "${LARAVEL_SUBDOMAIN:-}" ]] || die "LARAVEL_SUBDOMAIN is empty."
[[ -n "${HTML5_SUBDOMAIN:-}" ]] || die "HTML5_SUBDOMAIN is empty."

log_info "Updating package lists and installing necessary packages..."
sudo apt-get update
sudo apt-get install -y software-properties-common
sudo add-apt-repository -y ppa:ondrej/php >/dev/null 2>&1 || true
sudo apt-get update
sudo DEBIAN_FRONTEND=noninteractive apt-get install -y apache2 mysql-server \
  "php${PHP_VERSION}" "php${PHP_VERSION}-mysql" "libapache2-mod-php${PHP_VERSION}" \
  "php${PHP_VERSION}-cli" "php${PHP_VERSION}-zip" "php${PHP_VERSION}-xml" \
  "php${PHP_VERSION}-mbstring" "php${PHP_VERSION}-curl" "php${PHP_VERSION}-gd" \
  "php${PHP_VERSION}-bcmath" "php${PHP_VERSION}-intl" "php${PHP_VERSION}-redis" \
  php-imagick libmagickwand-dev unzip git curl rsync || die "Package install failed."

# Prefer PHP 8.4 for Apache when available.
sudo a2dismod php8.3 2>/dev/null || true
sudo a2enmod "php${PHP_VERSION}" 2>/dev/null || true

if [ -f "${SUBDOMAIN_FILE}" ] && grep -q '^DB_PASS=' "${SUBDOMAIN_FILE}"; then
  # shellcheck disable=SC1090
  source "${SUBDOMAIN_FILE}"
fi
if [[ -z "${DB_PASS:-}" ]]; then
  DB_PASS="$(openssl rand -hex 16)"
  if grep -q '^DB_PASS=' "${SUBDOMAIN_FILE}" 2>/dev/null; then
    sed -i "s|^DB_PASS=.*|DB_PASS=${DB_PASS}|" "${SUBDOMAIN_FILE}"
  else
    echo "DB_PASS=${DB_PASS}" >>"${SUBDOMAIN_FILE}"
  fi
fi

log_info "Ensuring MySQL database and user..."
sudo systemctl enable --now mysql 2>/dev/null || sudo systemctl enable --now mariadb 2>/dev/null || true
ensure_mysql_db "${DB_PASS}"

if [ -d "${APP_DIR}/.git" ]; then
  log_info "Updating the Laravel project repository..."
  cd "${APP_DIR}"
  current_url="$(git remote get-url origin 2>/dev/null || true)"
  if [[ "${current_url}" == *"powerps-core"* ]]; then
    log_warn "Switching origin from powerps-core to telegram-vpn-seller-bot-v2..."
    git remote set-url origin "${CORE_REPO}"
  fi
  GIT_TERMINAL_PROMPT=0 git fetch origin main || die "git fetch failed for core."
  git reset --hard origin/main
else
  log_info "Cloning Laravel project repository..."
  sudo rm -rf "${APP_DIR}"
  git clone "${CORE_REPO}" "${APP_DIR}" || die "Failed to clone core repo."
  cd "${APP_DIR}"
fi

remove_phpbolt
sudo systemctl restart apache2 || true

export PATH="/usr/local/bin:${PATH}"
if [ ! -x /usr/local/bin/composer ]; then
  log_info "Installing official Composer..."
  curl -fsSL https://getcomposer.org/installer -o /tmp/powerps-composer-setup.php \
    || die "Failed to download Composer installer."
  sudo php /tmp/powerps-composer-setup.php --install-dir=/usr/local/bin --filename=composer --quiet \
    || die "Failed to install Composer."
  rm -f /tmp/powerps-composer-setup.php
fi

log_info "Installing Composer dependencies..."
cd "${APP_DIR}"
COMPOSER_ALLOW_SUPERUSER=1 composer install --no-interaction --prefer-dist --optimize-autoloader \
  || die "composer install failed."

log_info "Setting permissions..."
sudo mkdir -p "${APP_DIR}/storage" "${APP_DIR}/bootstrap/cache"
sudo chown -R www-data:www-data "${APP_DIR}/storage" "${APP_DIR}/bootstrap/cache"
sudo chmod -R 775 "${APP_DIR}/storage" "${APP_DIR}/bootstrap/cache"

log_info "Setting up environment variables..."
if [ ! -f "${APP_DIR}/.env" ]; then
  cp "${APP_DIR}/.env.example" "${APP_DIR}/.env"
  sed -i '/^APP_NAME=/d' "${APP_DIR}/.env"
  echo "APP_NAME=Laravel" >>"${APP_DIR}/.env"
  sed -i '/^APP_ENV=/d' "${APP_DIR}/.env"
  echo "APP_ENV=production" >>"${APP_DIR}/.env"
  sed -i '/^APP_KEY=/d' "${APP_DIR}/.env"
  echo "APP_KEY=" >>"${APP_DIR}/.env"
  sed -i '/^APP_DEBUG=/d' "${APP_DIR}/.env"
  echo "APP_DEBUG=false" >>"${APP_DIR}/.env"
  sed -i '/^APP_URL=/d' "${APP_DIR}/.env"
  echo "APP_URL=https://${LARAVEL_SUBDOMAIN}" >>"${APP_DIR}/.env"
  sed -i '/^FRONT_URL=/d' "${APP_DIR}/.env"
  echo "FRONT_URL=https://${HTML5_SUBDOMAIN}" >>"${APP_DIR}/.env"
  sed -i '/^DB_CONNECTION=/d' "${APP_DIR}/.env"
  echo "DB_CONNECTION=mysql" >>"${APP_DIR}/.env"
  sed -i '/^DB_HOST=/d' "${APP_DIR}/.env"
  echo "DB_HOST=127.0.0.1" >>"${APP_DIR}/.env"
  sed -i '/^DB_PORT=/d' "${APP_DIR}/.env"
  echo "DB_PORT=3306" >>"${APP_DIR}/.env"
  sed -i '/^DB_DATABASE=/d' "${APP_DIR}/.env"
  sed -i '/^DB_USERNAME=/d' "${APP_DIR}/.env"
  sed -i '/^DB_PASSWORD=/d' "${APP_DIR}/.env"
  echo "DB_DATABASE=${DB_NAME}" >>"${APP_DIR}/.env"
  echo "DB_USERNAME=${DB_USER}" >>"${APP_DIR}/.env"
  echo "DB_PASSWORD=${DB_PASS}" >>"${APP_DIR}/.env"

  read -r -p "Enter your Bot token (e.g., botxxxxxxxxxxxxxxx): " TELEGRAM_BOT_TOKEN
  sed -i '/^TELEGRAM_BOT_TOKEN=/d' "${APP_DIR}/.env"
  echo "TELEGRAM_BOT_TOKEN=${TELEGRAM_BOT_TOKEN}" >>"${APP_DIR}/.env"

  read -r -p "Enter your Bot admin ID (e.g., 123456789): " TELEGRAM_ADMIN_ID
  sed -i '/^TELEGRAM_ADMIN_ID=/d' "${APP_DIR}/.env"
  echo "TELEGRAM_ADMIN_ID=${TELEGRAM_ADMIN_ID}" >>"${APP_DIR}/.env"

  sed -i '/^TELEGRAM_API_ENDPOINT=/d' "${APP_DIR}/.env"
  echo "TELEGRAM_API_ENDPOINT=https://api.telegram.org" >>"${APP_DIR}/.env"

  read -r -p "Enter your Zarinpal Merchant ID (optional): " ZARINPAL_MERCHANT_ID
  sed -i '/^ZARINPAL_MERCHANT_ID=/d' "${APP_DIR}/.env"
  echo "ZARINPAL_MERCHANT_ID=${ZARINPAL_MERCHANT_ID}" >>"${APP_DIR}/.env"

  read -r -p "Enter your NOWPAYMENTS API KEY (optional): " NOWPAYMENTS_API_KEY
  sed -i '/^NOWPAYMENTS_API_KEY=/d' "${APP_DIR}/.env"
  echo "NOWPAYMENTS_API_KEY=${NOWPAYMENTS_API_KEY}" >>"${APP_DIR}/.env"
fi

log_info "Generating app key..."
if grep -qE '^APP_KEY=base64:.+' "${APP_DIR}/.env"; then
  log_info "APP_KEY already set; skipping."
else
  php artisan key:generate --force
fi

log_info "Running migrations..."
php artisan migrate --force || die "Migration failed. Check DB credentials in ${APP_DIR}/.env"
php artisan storage:link --force --no-interaction 2>/dev/null || true

if [ ! -d "/var/www/html/phpmyadmin" ]; then
  log_info "Installing PHPMyAdmin..."
  cd /var/www/html
  wget -q https://www.phpmyadmin.net/downloads/phpMyAdmin-latest-all-languages.zip -O phpMyAdmin-latest-all-languages.zip \
    || log_warn "phpMyAdmin download failed; skipping."
  if [ -f phpMyAdmin-latest-all-languages.zip ]; then
    unzip -qo phpMyAdmin-latest-all-languages.zip
    mv phpMyAdmin-*-all-languages phpmyadmin
    rm -f phpMyAdmin-latest-all-languages.zip
  fi
fi

log_info "Setting up Apache virtual host for Laravel..."
sudo tee /etc/apache2/sites-available/powerps-core.conf >/dev/null <<EOT
<VirtualHost *:80>
    ServerName ${LARAVEL_SUBDOMAIN}
    DocumentRoot ${APP_DIR}/public
    <Directory ${APP_DIR}>
        AllowOverride All
        Require all granted
    </Directory>
    ErrorLog \${APACHE_LOG_DIR}/laravel-error.log
    CustomLog \${APACHE_LOG_DIR}/laravel-access.log combined
</VirtualHost>
EOT

WEBAPP_ENV_BACKUP=""
if [ -f "${WEBAPP_DIR}/assets/.env" ]; then
  WEBAPP_ENV_BACKUP="$(mktemp)"
  cp "${WEBAPP_DIR}/assets/.env" "${WEBAPP_ENV_BACKUP}"
fi

if [ -d "${WEBAPP_DIR}/.git" ]; then
  log_info "Updating the HTML5 project repository..."
  cd "${WEBAPP_DIR}"
  GIT_TERMINAL_PROMPT=0 git fetch origin main || die "git fetch failed for webapp."
  git reset --hard origin/main
else
  log_info "Cloning HTML5 project repository..."
  sudo rm -rf "${WEBAPP_DIR}"
  git clone "${WEBAPP_REPO}" "${WEBAPP_DIR}" || die "Failed to clone webapp repo."
  cd "${WEBAPP_DIR}"
fi

mkdir -p "${WEBAPP_DIR}/assets"
if [ -n "${WEBAPP_ENV_BACKUP}" ] && [ -f "${WEBAPP_ENV_BACKUP}" ]; then
  cp "${WEBAPP_ENV_BACKUP}" "${WEBAPP_DIR}/assets/.env"
  rm -f "${WEBAPP_ENV_BACKUP}"
else
  echo "BASE_URL=https://${LARAVEL_SUBDOMAIN}" >"${WEBAPP_DIR}/assets/.env"
fi
if grep -q '^BASE_URL=' "${WEBAPP_DIR}/assets/.env"; then
  sed -i "s|^BASE_URL=.*|BASE_URL=https://${LARAVEL_SUBDOMAIN}|" "${WEBAPP_DIR}/assets/.env"
else
  echo "BASE_URL=https://${LARAVEL_SUBDOMAIN}" >>"${WEBAPP_DIR}/assets/.env"
fi

log_info "Setting up Apache virtual host for HTML5 project..."
sudo tee /etc/apache2/sites-available/powerps-webapp.conf >/dev/null <<EOT
<VirtualHost *:80>
    ServerName ${HTML5_SUBDOMAIN}
    DocumentRoot ${WEBAPP_DIR}
    <Directory ${WEBAPP_DIR}>
        AllowOverride All
        Options Indexes FollowSymLinks
        Require all granted
    </Directory>
    ErrorLog \${APACHE_LOG_DIR}/html5-error.log
    CustomLog \${APACHE_LOG_DIR}/html5-access.log combined
</VirtualHost>
EOT

sudo a2ensite powerps-core powerps-webapp 2>/dev/null || true
sudo a2enmod rewrite
sudo systemctl restart apache2 || die "Apache restart failed."

ensure_hosts_entry "${LARAVEL_SUBDOMAIN}"
ensure_hosts_entry "${HTML5_SUBDOMAIN}"

log_info "Adding schedule to cron job..."
upsert_cron "php artisan schedule:run" "* * * * * cd ${APP_DIR} && php artisan schedule:run >> /dev/null 2>&1"
upsert_cron "@reboot systemctl restart apache2" "@reboot systemctl restart apache2"
upsert_cron "@reboot systemctl restart mysql" "@reboot systemctl restart mysql"

# Drop legacy artisan-serve reboot jobs if present.
tmp_cron="$(mktemp)"
crontab -l 2>/dev/null | grep -v 'artisan serve' >"${tmp_cron}" || true
crontab "${tmp_cron}" 2>/dev/null || true
rm -f "${tmp_cron}"

echo -e "${CYAN}==============================${NC}"
echo -e "${YELLOW}  Setup Complete!${NC}"
echo -e "${CYAN}==============================${NC}"
log_info "PowerPs installation complete!"
echo -e "${YELLOW}Core: ${CORE_REPO}${NC}"
echo -e "${YELLOW}WebApp: ${WEBAPP_REPO}${NC}"
echo -e "${YELLOW}Preferred installer: https://github.com/rezahajrahimi/powerps-core-scripts${NC}"
