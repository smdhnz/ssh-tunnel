#!/bin/sh
# 環境変数だけで frpc 設定を生成する
# 必須: TOKEN, NAME
# HTTP: TARGET=app:3000（NAMEがサブドメインになる）
# TCP : TYPE=tcp TARGET=server:25565 REMOTE_PORT=25565
# SERVER は既定 tunnel.fumiya.dev:27000
set -eu
SERVER="${SERVER:-tunnel.fumiya.dev:27000}"
HOST="${SERVER%:*}"
PORT="${SERVER##*:}"
TARGET_HOST="${TARGET%:*}"
TARGET_PORT="${TARGET##*:}"
TYPE="${TYPE:-http}"

cat > /tmp/frpc.toml <<TOML
serverAddr = "$HOST"
serverPort = $PORT
auth.method = "token"
auth.token = "$TOKEN"
transport.tls.enable = true

[[proxies]]
name = "$NAME"
type = "$TYPE"
localIP = "$TARGET_HOST"
localPort = $TARGET_PORT
TOML

if [ "$TYPE" = "tcp" ]; then
  echo "remotePort = ${REMOTE_PORT:-$TARGET_PORT}" >> /tmp/frpc.toml
else
  echo "subdomain = \"$NAME\"" >> /tmp/frpc.toml
fi

exec frpc -c /tmp/frpc.toml
