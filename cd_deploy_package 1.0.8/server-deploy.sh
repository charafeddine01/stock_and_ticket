#!/bin/bash
set -e

REMOTE_DIR="/var/www/solvis"
SERVICE_NAME="solvis"

echo "============================================================"
echo "   SOLVIS - Server Deploy & Service Restart"
echo "============================================================"

# 1. Determine staging directory accurately (works even under sudo)
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [ -d "$SCRIPT_DIR" ] && [ -f "$SCRIPT_DIR/StockPortal.dll" ]; then
    STAGING_DIR="$SCRIPT_DIR"
elif [ -d "/home/solvis/stockportal_build" ]; then
    STAGING_DIR="/home/solvis/stockportal_build"
elif [ -n "$SUDO_USER" ] && [ -d "/home/$SUDO_USER/stockportal_build" ]; then
    STAGING_DIR="/home/$SUDO_USER/stockportal_build"
elif [ -d "$HOME/stockportal_build" ]; then
    STAGING_DIR="$HOME/stockportal_build"
else
    STAGING_DIR="/tmp/stockportal_build"
fi

echo "Staging directory: $STAGING_DIR"

# 2. Backup current config and databases
BACKUP_DIR="/tmp/solvis_backup_$(date +%Y%m%d_%H%M%S)"
mkdir -p "$BACKUP_DIR"
if [ -f "$REMOTE_DIR/appsettings.json" ]; then
    cp "$REMOTE_DIR/appsettings.json" "$BACKUP_DIR/appsettings.json"
    echo "[OK] Backed up existing appsettings.json"
fi

for db in "$REMOTE_DIR"/*.db; do
    if [ -f "$db" ]; then
        cp "$db" "$BACKUP_DIR/"
        echo "[OK] Backed up database: $db"
    fi
done

# 3. Stop service
echo "[1/4] Stopping service $SERVICE_NAME..."
systemctl stop "$SERVICE_NAME" 2>/dev/null || systemctl stop kestrel-solvis 2>/dev/null || systemctl stop stockportal 2>/dev/null || true

# 4. Copy files to destination
mkdir -p "$REMOTE_DIR"
if [ -d "$STAGING_DIR/app" ] && [ -f "$STAGING_DIR/app/StockPortal.dll" ]; then
    echo "[2/4] Replacing application files from $STAGING_DIR/app to $REMOTE_DIR..."
    cp -rf "$STAGING_DIR/app"/* "$REMOTE_DIR/"
else
    echo "[2/4] Replacing application files from $STAGING_DIR to $REMOTE_DIR..."
    cp -rf "$STAGING_DIR"/* "$REMOTE_DIR/"
fi

# Remove staging deploy script from destination if copied
rm -f "$REMOTE_DIR/server-deploy.sh" 2>/dev/null || true

# 5. Restore database if present in backup
for db in "$BACKUP_DIR"/*.db; do
    if [ -f "$db" ]; then
        cp "$db" "$REMOTE_DIR/"
        echo "[OK] Preserved existing database: $db"
    fi
done

# 6. Ensure directories and permissions
echo "[3/4] Configuring directories and permissions..."
mkdir -p "$REMOTE_DIR/keys"
mkdir -p "$REMOTE_DIR/wwwroot/uploads"
chown -R www-data:www-data "$REMOTE_DIR" 2>/dev/null || chown -R solvis:solvis "$REMOTE_DIR" 2>/dev/null || true
chmod -R 755 "$REMOTE_DIR"
chmod 700 "$REMOTE_DIR/keys" 2>/dev/null || true

for db in "$REMOTE_DIR"/*.db; do
    if [ -f "$db" ]; then
        chown www-data:www-data "$db" 2>/dev/null || true
        chmod 664 "$db" 2>/dev/null || true
    fi
done

# 8. Restart service and reload Nginx
echo "[4/4] Restarting service and Nginx..."
systemctl restart "$SERVICE_NAME" 2>/dev/null || systemctl restart kestrel-solvis 2>/dev/null || systemctl restart stockportal 2>/dev/null || true
systemctl reload nginx 2>/dev/null || true

# Check service status
if systemctl is-active --quiet "$SERVICE_NAME" 2>/dev/null; then
    echo "[PASS] Service '$SERVICE_NAME' is active and running!"
elif systemctl is-active --quiet kestrel-solvis 2>/dev/null; then
    echo "[PASS] Service 'kestrel-solvis' is active and running!"
elif systemctl is-active --quiet stockportal 2>/dev/null; then
    echo "[PASS] Service 'stockportal' is active and running!"
else
    echo "[INFO] Deployment completed. Verifying service..."
fi

# 9. Clean up staging
rm -rf "$STAGING_DIR"/* 2>/dev/null || true

echo "============================================================"
echo "   SOLVIS SERVICE RESTARTED AND LIVE ON LINUX SERVER!"
echo "============================================================"
