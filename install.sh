#!/bin/bash
set -euo pipefail

# Legacy installer kept in-repo for compatibility.
# Preferred: https://github.com/rezahajrahimi/powerps-core-scripts

CORE_REPO="https://github.com/rezahajrahimi/telegram-vpn-seller-bot-v2.git"
WEBAPP_REPO="https://github.com/rezahajrahimi/powerps-webapp.git"
APP_DIR="/var/www/html/laravel-app"
WEBAPP_DIR="/var/www/html/powerps-webapp"
PHP_VERSION="8.4"

# Color codes
GREEN='\033[0;32m'
CYAN='\033[0;36m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

# Pretty title
echo -e "${CYAN}==============================${NC}"
echo -e "${YELLOW}  Setting up or Updating your core and WebApp PowerPs${NC}"
echo -e "${CYAN}==============================${NC}"
echo -e "${YELLOW}Core repo: ${CORE_REPO}${NC}"
echo -e "${YELLOW}WebApp repo: ${WEBAPP_REPO}${NC}"

# File to store subdomains
SUBDOMAIN_FILE="subdomains.conf"

# Check if the subdomains file exists
if [ -f "$SUBDOMAIN_FILE" ]; then
    source $SUBDOMAIN_FILE

    # Ask user if they want to install or uninstall
    echo -e "${YELLOW}Subdomains are already set. Do you want to install or uninstall?${NC}"
    select choice in "Install" "Uninstall"; do
        case $choice in
            Install)
                break
                ;;
            Uninstall)
                echo -e "${GREEN}Uninstalling configurations...${NC}"

                # Stop Laravel server
                pkill -f artisan

                # Remove Laravel application
                sudo rm -rf /var/www/html/laravel-app

                # Remove MySQL database and user
                sudo mysql -e "DROP DATABASE ${DB_NAME};"
                sudo mysql -e "DROP USER '${DB_USER}'@'localhost';"
                sudo mysql -e "FLUSH PRIVILEGES;"

                # Remove Apache virtual hosts
                sudo rm /etc/apache2/sites-available/powerps-core.conf
                sudo rm /etc/apache2/sites-available/powerps-webapp.conf
                sudo a2dissite powerps-core
                sudo a2dissite powerps-webapp

                # Restart Apache
                sudo systemctl restart apache2

                # Remove PHPMyAdmin
                sudo rm -rf /var/www/html/phpmyadmin

                # Remove cron jobs
                crontab -l | grep -v 'cd /var/www/html/laravel-app && php artisan schedule:run' | crontab -
                crontab -l | grep -v '@reboot systemctl restart apache2' | crontab -
                crontab -l | grep -v '@reboot systemctl restart mysql' | crontab -
                crontab -l | grep -v '@reboot /usr/bin/php /var/www/html/laravel-app/artisan serve &' | crontab -

                echo -e "${GREEN}Uninstallation complete!${NC}"
                exit 0
                ;;
        esac
    done
else
    read -p "Enter your Core subdomain (e.g., core.domain.com): " LARAVEL_SUBDOMAIN
    read -p "Enter your WebApp subdomain (e.g., web.domain.com): " HTML5_SUBDOMAIN
    echo "LARAVEL_SUBDOMAIN=$LARAVEL_SUBDOMAIN" > $SUBDOMAIN_FILE
    echo "HTML5_SUBDOMAIN=$HTML5_SUBDOMAIN" >> $SUBDOMAIN_FILE
fi
# Update package lists and install necessary packages
echo -e "${GREEN}Updating package lists and installing necessary packages...${NC}"
sudo apt-get update
sudo apt-get install -y software-properties-common
sudo add-apt-repository -y ppa:ondrej/php >/dev/null 2>&1 || true
sudo apt-get update
sudo apt-get install -y apache2 mysql-server \
  "php${PHP_VERSION}" "php${PHP_VERSION}-mysql" "libapache2-mod-php${PHP_VERSION}" \
  "php${PHP_VERSION}-cli" "php${PHP_VERSION}-zip" "php${PHP_VERSION}-xml" \
  "php${PHP_VERSION}-mbstring" "php${PHP_VERSION}-curl" "php${PHP_VERSION}-gd" \
  "php${PHP_VERSION}-bcmath" "php${PHP_VERSION}-intl" "php${PHP_VERSION}-redis" \
  php-imagick libmagickwand-dev unzip git expect rsync curl

# Secure MySQL Installation using expect
echo -e "${GREEN}Securing MySQL Installation...${NC}"
SECURE_MYSQL=$(expect -c "
set timeout 10
spawn sudo mysql_secure_installation
expect \"VALIDATE PASSWORD COMPONENT can be used to test passwords\"
send \"n\r\"
expect \"New password:\"
send \"yourpassword\r\"
expect \"Re-enter new password:\"
send \"yourpassword\r\"
expect \"Do you wish to continue with the password provided?\"
send \"y\r\"
expect \"Remove anonymous users?\"
send \"y\r\"
expect \"Disallow root login remotely?\"
send \"y\r\"
expect \"Remove test database and access to it?\"
send \"y\r\"
expect \"Reload privilege tables now?\"
send \"y\r\"
expect eof
")
echo "$SECURE_MYSQL"

# Create MySQL database and user
DB_NAME='powerps_db'
DB_USER='powerps_user'
DB_PASS=$(openssl rand -base64 12)

echo -e "${GREEN}Creating MySQL database and user...${NC}"
sudo mysql -e "CREATE DATABASE ${DB_NAME};"
sudo mysql -e "CREATE USER '${DB_USER}'@'localhost' IDENTIFIED BY '${DB_PASS}';"
sudo mysql -e "GRANT ALL PRIVILEGES ON ${DB_NAME}.* TO '${DB_USER}'@'localhost';"
sudo mysql -e "FLUSH PRIVILEGES;"

remove_phpbolt() {
    echo -e "${GREEN}Removing legacy phpBolt config (if any)...${NC}"
    sudo sed -i '/bolt\.so/d' "/etc/php/${PHP_VERSION}/apache2/php.ini" 2>/dev/null || true
    sudo sed -i '/bolt\.so/d' "/etc/php/${PHP_VERSION}/cli/php.ini" 2>/dev/null || true
    sudo sed -i '/bolt\.so/d' /etc/php/8.3/apache2/php.ini 2>/dev/null || true
    sudo sed -i '/bolt\.so/d' /etc/php/8.3/cli/php.ini 2>/dev/null || true
    sudo phpdismod -v "${PHP_VERSION}" bolt 2>/dev/null || true
    rm -f "${APP_DIR}/bolt.so" "${APP_DIR}/public/bolt.so" 2>/dev/null || true
}

# Check if the Laravel project directory exists
if [ -d "${APP_DIR}/.git" ]; then
    echo -e "${GREEN}Updating the Laravel project repository...${NC}"
    cd "${APP_DIR}"
    current_url="$(git remote get-url origin 2>/dev/null || true)"
    if [[ "${current_url}" == *"powerps-core"* ]]; then
        echo -e "${YELLOW}Switching origin from powerps-core to telegram-vpn-seller-bot-v2...${NC}"
        git remote set-url origin "${CORE_REPO}"
    fi
    git fetch origin main
    git reset --hard origin/main
else
    echo -e "${GREEN}Cloning Laravel project repository...${NC}"
    sudo rm -rf "${APP_DIR}"
    git clone "${CORE_REPO}" "${APP_DIR}"
    cd "${APP_DIR}"
fi

remove_phpbolt

# Restart Apache to apply changes
echo -e "${GREEN}Restarting Apache to apply changes...${NC}"
sudo systemctl restart apache2

# Ensure Composer is available
if ! command -v composer >/dev/null 2>&1; then
    echo -e "${GREEN}Installing Composer...${NC}"
    curl -fsSL https://getcomposer.org/installer | php
    sudo mv composer.phar /usr/local/bin/composer
fi

# Install Composer dependencies
echo -e "${GREEN}Installing Composer dependencies...${NC}"
composer install --no-interaction --prefer-dist --optimize-autoloader

# Set permissions for Laravel storage and bootstrap/cache directories
echo -e "${GREEN}Setting permissions...${NC}"
sudo chown -R www-data:www-data "${APP_DIR}/storage"
sudo chown -R www-data:www-data "${APP_DIR}/bootstrap/cache"
sudo chmod -R 775 "${APP_DIR}/storage"
sudo chmod -R 775 "${APP_DIR}/bootstrap/cache"


# Set up environment variables if not already set
echo -e "${GREEN}Setting up environment variables...${NC}"
if [ ! -f "${APP_DIR}/.env" ]; then
    cp "${APP_DIR}/.env.example" "${APP_DIR}/.env"
    sed -i '/APP_NAME/d' "${APP_DIR}/.env"
    echo "APP_NAME=Laravel" >> "${APP_DIR}/.env"

    # Refresh APP_ENV / APP_KEY / APP_DEBUG for production
    sed -i '/APP_ENV/d' "${APP_DIR}/.env"
    echo "APP_ENV=production" >> "${APP_DIR}/.env"
    sed -i '/APP_KEY/d' "${APP_DIR}/.env"
    echo "APP_KEY=" >> "${APP_DIR}/.env"

    sed -i '/APP_DEBUG/d' "${APP_DIR}/.env"
    echo "APP_DEBUG=false" >> "${APP_DIR}/.env"

    sed -i '/APP_URL/d' "${APP_DIR}/.env"
    echo "APP_URL=https://${LARAVEL_SUBDOMAIN}" >> "${APP_DIR}/.env"
    echo "FRONT_URL=https://${HTML5_SUBDOMAIN}" >> "${APP_DIR}/.env"

    sed -i '/DB_CONNECTION/d' "${APP_DIR}/.env"
    echo "DB_CONNECTION=mysql" >> "${APP_DIR}/.env"
    sed -i '/DB_HOST/d' "${APP_DIR}/.env"
    echo "DB_HOST=127.0.0.1" >> "${APP_DIR}/.env"
    sed -i '/DB_PORT/d' "${APP_DIR}/.env"
    echo "DB_PORT=3306" >> "${APP_DIR}/.env"
    sed -i '/DB_DATABASE/d' "${APP_DIR}/.env"
    sed -i '/DB_USERNAME/d' "${APP_DIR}/.env"
    sed -i '/DB_PASSWORD/d' "${APP_DIR}/.env"
    echo "DB_DATABASE=${DB_NAME}" >> "${APP_DIR}/.env"
    echo "DB_USERNAME=${DB_USER}" >> "${APP_DIR}/.env"
    echo "DB_PASSWORD=${DB_PASS}" >> "${APP_DIR}/.env"
    # read & set telegram token
    read -p "Enter your Bot token (e.g., botxxxxxxxxxxxxxxx): " TELEGRAM_BOT_TOKEN
    sed -i '/TELEGRAM_BOT_TOKEN/d' "${APP_DIR}/.env"
    echo "TELEGRAM_BOT_TOKEN=${TELEGRAM_BOT_TOKEN}" >> "${APP_DIR}/.env"

    read -p "Enter your Bot admin ID (e.g., 123456789): " TELEGRAM_ADMIN_ID
    sed -i '/TELEGRAM_ADMIN_ID/d' "${APP_DIR}/.env"
    echo "TELEGRAM_ADMIN_ID=${TELEGRAM_ADMIN_ID}" >> "${APP_DIR}/.env"

    sed -i '/TELEGRAM_API_ENDPOINT/d' "${APP_DIR}/.env"
    echo "TELEGRAM_API_ENDPOINT=https://api.telegram.org" >> "${APP_DIR}/.env"

    # read & set ZARINPAL MERCHANT ID and NOWPAYMENTS API KEY tokens
    read -p "Enter your Zarinpal Merchant ID (e.g., xxxxxxxx-sssssss-xxxxxxxx): " ZARINPAL_MERCHANT_ID
    sed -i '/ZARINPAL_MERCHANT_ID/d' "${APP_DIR}/.env"
    echo "ZARINPAL_MERCHANT_ID=${ZARINPAL_MERCHANT_ID}" >> "${APP_DIR}/.env"

    read -p "Enter your NOWPAYMENTS API KEY (e.g., xxxxxxxx-sssssss-xxxxxxxx): " NOWPAYMENTS_API_KEY
    sed -i '/NOWPAYMENTS_API_KEY/d' "${APP_DIR}/.env"
    echo "NOWPAYMENTS_API_KEY=${NOWPAYMENTS_API_KEY}" >> "${APP_DIR}/.env"

fi

# Generate app key
echo -e "${GREEN}Generating app key...${NC}"
php artisan key:generate --force

# Run migrations
echo -e "${GREEN}Running migrations...${NC}"
php artisan migrate --force
# Run Link Storage
php artisan storage:link
# Check if phpMyAdmin is installed
if [ -d "/var/www/html/phpmyadmin" ]; then
    echo -e "${GREEN}phpMyAdmin is already installed.${NC}"
else
    # Install PHPMyAdmin
    echo -e "${GREEN}Installing PHPMyAdmin...${NC}"
    cd /var/www/html
    wget https://www.phpmyadmin.net/downloads/phpMyAdmin-latest-all-languages.zip
    unzip phpMyAdmin-latest-all-languages.zip
    mv phpMyAdmin-*-all-languages phpmyadmin
    rm phpMyAdmin-latest-all-languages.zip
fi

# Set up Apache virtual host for Laravel
echo -e "${GREEN}Setting up Apache virtual host for Laravel...${NC}"
sudo bash -c "cat <<EOT > /etc/apache2/sites-available/powerps-core.conf
<VirtualHost *:80>
    ServerName ${LARAVEL_SUBDOMAIN}
    DocumentRoot ${APP_DIR}/public
    <Directory ${APP_DIR}>
        AllowOverride All
    </Directory>
    ErrorLog \${APACHE_LOG_DIR}/laravel-error.log
    CustomLog \${APACHE_LOG_DIR}/laravel-access.log combined
</VirtualHost>
EOT"

# Check if the HTML5 project directory exists
WEBAPP_ENV_BACKUP=""
if [ -f "${WEBAPP_DIR}/assets/.env" ]; then
    WEBAPP_ENV_BACKUP="$(mktemp)"
    cp "${WEBAPP_DIR}/assets/.env" "${WEBAPP_ENV_BACKUP}"
fi

if [ -d "${WEBAPP_DIR}/.git" ]; then
    echo -e "${GREEN}Updating the HTML5 project repository...${NC}"
    cd "${WEBAPP_DIR}"
    git fetch origin main
    git reset --hard origin/main
else
    echo -e "${GREEN}Cloning HTML5 project repository...${NC}"
    sudo rm -rf "${WEBAPP_DIR}"
    git clone "${WEBAPP_REPO}" "${WEBAPP_DIR}"
    cd "${WEBAPP_DIR}"
fi

mkdir -p "${WEBAPP_DIR}/assets"
if [ -n "${WEBAPP_ENV_BACKUP}" ] && [ -f "${WEBAPP_ENV_BACKUP}" ]; then
    cp "${WEBAPP_ENV_BACKUP}" "${WEBAPP_DIR}/assets/.env"
    rm -f "${WEBAPP_ENV_BACKUP}"
else
    echo "BASE_URL=https://${LARAVEL_SUBDOMAIN}" > "${WEBAPP_DIR}/assets/.env"
fi
sed -i "s|^BASE_URL=.*|BASE_URL=https://${LARAVEL_SUBDOMAIN}|" "${WEBAPP_DIR}/assets/.env"

# Set up Apache virtual host for HTML5 project
echo -e "${GREEN}Setting up Apache virtual host for HTML5 project...${NC}"
sudo bash -c "cat <<EOT > /etc/apache2/sites-available/powerps-webapp.conf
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
EOT"

# Enable Apache virtual hosts
sudo a2ensite powerps-core
sudo a2ensite powerps-webapp
sudo a2enmod rewrite
sudo systemctl restart apache2

# Add domain entries to /etc/hosts
echo "127.0.0.1 ${LARAVEL_SUBDOMAIN}" | sudo tee -a /etc/hosts
echo "127.0.0.1 ${HTML5_SUBDOMAIN}" | sudo tee -a /etc/hosts

# Add schedule to cron job (idempotent)
echo -e "${GREEN}Adding schedule to cron job...${NC}"
CRON_SCHEDULE="* * * * * cd ${APP_DIR} && php artisan schedule:run >> /dev/null 2>&1"
(crontab -l 2>/dev/null | grep -v 'php artisan schedule:run' ; echo "${CRON_SCHEDULE}") | crontab -

# Ensure services start on reboot
echo -e "${GREEN}Ensuring services start on reboot...${NC}"
(crontab -l 2>/dev/null | grep -v '@reboot systemctl restart apache2' ; echo "@reboot systemctl restart apache2") | crontab -
(crontab -l 2>/dev/null | grep -v '@reboot systemctl restart mysql' ; echo "@reboot systemctl restart mysql") | crontab -
# Prefer Apache vhost over artisan serve in production
(crontab -l 2>/dev/null | grep -v 'artisan serve' || true) | crontab -

# Completion message
echo -e "${CYAN}==============================${NC}"
echo -e "${YELLOW}  Setup Complete!${NC}"
echo -e "${CYAN}==============================${NC}"
echo -e "${GREEN}PowerPs installation complete!${NC}"
echo -e "${YELLOW}Core: ${CORE_REPO}${NC}"
echo -e "${YELLOW}WebApp: ${WEBAPP_REPO}${NC}"
echo -e "${YELLOW}Preferred installer: https://github.com/rezahajrahimi/powerps-core-scripts${NC}"
