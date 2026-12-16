#!/bin/bash

DEMO_DIR="$(cd "$(dirname "$0")" && pwd)"
source "$DEMO_DIR/.env" || exit 1
: "${VIP:?请在 .env 中设置 VIP}"

URL=${1:-https://www.example.com/orders/1}

while true; do
    if out=$(curl --noproxy '*' -sk --max-time 6 \
        --resolve "www.example.com:443:$VIP" \
        -D - -o /dev/null "$URL" 2>/dev/null); then
        result=$(printf '%s\n' "$out" \
            | grep -iE '^HTTP/|^X-Served-By:|^X-App:|^X-Cache:' \
            | tr -d '\r' \
            | tr '\n' ' ')
        echo "$(date +%T)  $result"
    else
        echo "$(date +%T)  请求失败或超时"
    fi
    sleep 1
done
