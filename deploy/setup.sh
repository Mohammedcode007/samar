#!/usr/bin/env bash
# Runs on the server (Ubuntu or Debian), first time and after every new version.
#   sudo bash deploy/setup.sh [file with the settings of your computer]
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT=$PWD; ENV=backend/.env; SITE=.env
[ "$(id -u)" = 0 ] || { echo "Run it with sudo."; exit 1; }
umask 077

value() { { grep -m1 "^$1=" "$2" 2>/dev/null || true; } | cut -d= -f2-; }
put() { # put KEY VALUE FILE: replaces the line or adds it, whatever characters the value has
  K=$1 V=$2 awk 'BEGIN{k=ENVIRON["K"]; v=ENVIRON["V"]} index($0,k"=")==1{if(!d)print k"="v; d=1; next} {print} END{if(!d)print k"="v}' "$3" > "$3.new"
  mv "$3.new" "$3"
}

# An nginx that already serves this server stays in front, and Samar is added to it as two more sites.
# Any other program on these ports: stop before anything changes.
FILES="-f $ROOT/deploy/docker-compose.yml"; NGINX=
if ! docker ps --format '{{.Names}}' 2>/dev/null | grep -q '^samar-caddy'; then
  busy=$(ss -Htlnp '( sport = :80 or sport = :443 )' 2>/dev/null || true)
  if [ -n "$busy" ] && ! grep -qv '"nginx"' <<< "$busy" && command -v nginx >/dev/null; then
    NGINX=/etc/nginx/conf.d/samar.conf; FILES="$FILES -f $ROOT/deploy/nginx.yml"
    echo "nginx already runs here. Samar will be added to it; its other sites stay as they are."
    nginx -t 2>/dev/null || { echo "The present nginx settings have an error, so nothing was changed. See: nginx -t"; exit 1; }
  elif [ -n "$busy" ]; then
    echo "Ports 80 and 443 are used by another program on this server. Nothing was changed."; echo "$busy"; exit 1
  fi
fi

# ---- 1. Addresses ----
touch $SITE
if [ -z "$(value API_DOMAIN $SITE)" ]; then
  echo; echo "Address of the backend, for example api.yourdomain.com"
  echo "No domain yet? Press Enter for a free test address."
  read -rp "Backend address: " api; api=${api#http*://}; api=${api%%/*}
  if [ -z "$api" ]; then
    ip=$(curl -4fsS https://api.ipify.org); api=api.${ip//./-}.sslip.io; admin=admin.${ip//./-}.sslip.io
  else
    read -rp "Dashboard address, for example admin.yourdomain.com: " admin; admin=${admin#http*://}; admin=${admin%%/*}
  fi
  [ -n "$admin" ] && [ "$admin" != "$api" ] || { echo "The dashboard needs its own address. Run this again."; exit 1; }
  put API_DOMAIN "$api" $SITE; put ADMIN_DOMAIN "$admin" $SITE
fi
API=$(value API_DOMAIN $SITE); ADMIN=$(value ADMIN_DOMAIN $SITE)

# ---- 2. Settings. The ones already on the server are never replaced ----
if [ ! -f $ENV ]; then
  if [ -n "${1:-}" ] && [ -f "$1" ]; then tr -d '\r' < "$1" > $ENV; else tr -d '\r' < backend/.env.example > $ENV; fi
  # The server gets its own secrets, so a test token never opens it.
  for k in JWT_ACCESS_SECRET JWT_REFRESH_SECRET JWT_ADMIN_SECRET; do put $k "$(head -c 48 /dev/urandom | od -An -tx1 | tr -d ' \n')" $ENV; done
fi
[ -z "${1:-}" ] || rm -f "$1"
case "$(value MONGODB_URI $ENV)" in
  ''|*127.0.0.1*|*localhost*)
    echo; echo "The MongoDB Atlas address: mongodb+srv://USER:PASSWORD@.../samar"
    read -rp "MONGODB_URI: " uri; uri=${uri//$'\r'/}
    case "$uri" in mongodb*) put MONGODB_URI "$uri" $ENV ;; *) echo "It must start with mongodb. Run this again."; exit 1 ;; esac ;;
esac
chown 1000:1000 $ENV; chmod 600 $ENV $SITE # 1000 is the user inside the container
mkdir -p backend/downloads; chmod -R a+rX backend/src backend/package*.json backend/downloads deploy admin-dashboard

# ---- 3. Docker, and swap memory for small servers ----
command -v docker >/dev/null && docker compose version >/dev/null 2>&1 || curl -fsSL https://get.docker.com | sh
if [ "$(awk '/MemTotal/{print int($2/1024)}' /proc/meminfo)" -lt 3000 ] && [ -z "$(swapon --noheadings)" ] && [ ! -e /swapfile ]; then
  fallocate -l 2G /swapfile && chmod 600 /swapfile && mkswap /swapfile >/dev/null && swapon /swapfile && echo '/swapfile none swap sw 0 0' >> /etc/fstab
fi

# ---- 4. One short command for everything later: samar update, samar logs, samar ps, samar restart ----
cat > /usr/local/bin/samar <<CMD
#!/bin/sh
# samar update: the last code from GitHub, then this setup again
if [ "\$1" = update ]; then cd "$ROOT" && git pull --ff-only && exec bash deploy/setup.sh; fi
exec docker compose --project-directory "$ROOT/deploy" $FILES --env-file "$ROOT/.env" "\$@"
CMD
chmod 755 /usr/local/bin/samar
S=/usr/local/bin/samar

$S build
$S run --rm -T backend npm run -s seed:catalog </dev/null || { echo; echo "The database did not answer. In Atlas open Network Access, add the IP of this server, then run this again:"; echo "  sudo bash $ROOT/deploy/setup.sh"; exit 1; }
read -rp "Create the merchant and admin accounts, or give them new passwords? (y/n, Enter = n): " team || team=n
case "$team" in y|Y) $S run --rm -T backend npm run -s accounts </dev/null || echo "The accounts were not made. Later: sudo samar run --rm backend npm run accounts" ;; esac
$S up -d --remove-orphans
if [ -z "$NGINX" ]; then
  $S restart caddy >/dev/null # reads a changed Caddyfile
else
  if ! grep -q "server_name $API;" $NGINX 2>/dev/null; then # certbot writes in this file later, so it is made once
    sed "s/API_DOMAIN/$API/; s/ADMIN_DOMAIN/$ADMIN/" deploy/nginx.conf > $NGINX; chmod 644 $NGINX
    nginx -t 2>/dev/null || { nginx -t || true; rm -f $NGINX; echo "nginx refused the new sites, so they were removed again."; exit 1; }
    nginx -s reload
  fi
  if ! grep -q ssl_certificate $NGINX; then
    command -v certbot >/dev/null && certbot plugins 2>/dev/null | grep -q nginx || { apt-get update -q; DEBIAN_FRONTEND=noninteractive apt-get install -yq certbot python3-certbot-nginx; }
    certbot --nginx -n --agree-tos --register-unsafely-without-email --redirect -d "$API" -d "$ADMIN" \
      || { echo "No certificate yet. Both addresses must point to this server, with ports 80 and 443 open. Then run this again."; exit 1; }
  fi
fi

# ---- 5. Is it open from outside? ----
echo "Waiting for the certificate..."
for _ in $(seq 24); do
  if curl -fsS --max-time 5 "https://$API/health/ready" 2>/dev/null; then
    echo; echo; echo "It works."; echo "  Backend:    https://$API"; echo "  Dashboard:  https://$ADMIN"; exit 0
  fi
  sleep 5
done
echo "Not open yet. Check that both addresses point to this server, and that ports 80 and 443 are open. Then look here:"
echo "  sudo samar ps"; echo "  sudo samar logs --tail 50 caddy backend"; exit 1
