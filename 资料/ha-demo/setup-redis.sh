#!/bin/bash
set -euo pipefail

DEMO_DIR="$(cd "$(dirname "$0")" && pwd)"
source "$DEMO_DIR/.env"
: "${NODE3:?请在 .env 中设置 NODE3}"

mkdir -p "$DEMO_DIR/redis"
cd "$DEMO_DIR/redis"

# 清理原有实验环境
if [ -f compose.yml ]; then
    docker compose down -v
fi

# 1. 生成 Redis 配置文件
for p in 6379 6380 6381; do
    mkdir -p "runtime-conf/$p"

    cat > "runtime-conf/$p/node.conf" <<EOC
port $p
bind 0.0.0.0
protected-mode no
appendonly yes
dir /data
replica-announce-ip $NODE3
replica-announce-port $p
EOC

    if [ "$p" != "6379" ]; then
        echo "replicaof $NODE3 6379" \
            >> "runtime-conf/$p/node.conf"
    fi
done

# 2. 生成 Sentinel 配置文件
for p in 26379 26380 26381; do
    mkdir -p "runtime-conf/$p"

    cat > "runtime-conf/$p/node.conf" <<EOC
port $p
bind 0.0.0.0
protected-mode no
dir /tmp
sentinel announce-ip $NODE3
sentinel announce-port $p
sentinel monitor mymaster $NODE3 6379 2
sentinel down-after-milliseconds mymaster 5000
sentinel failover-timeout mymaster 15000
sentinel parallel-syncs mymaster 1
EOC
done

# 3. 设置配置目录权限
docker run --rm --user 0:0 \
    -v "$PWD/runtime-conf:/conf:Z" \
    redis:7 sh -c \
    'chown -R redis:redis /conf && chmod -R u+rwX,go-rwx /conf'

# 4. 生成 Compose 配置文件
{
echo "name: ha-demo-redis"
echo "services:"

for p in 6379 6380 6381; do
cat <<EOC
  redis-$p:
    image: redis:7
    container_name: redis-$p
    network_mode: host
    command: redis-server /etc/redis/node.conf
    volumes:
      - ./runtime-conf/$p:/etc/redis:Z
      - data-$p:/data
EOC
done

for p in 26379 26380 26381; do
cat <<EOC
  redis-$p:
    image: redis:7
    container_name: redis-$p
    network_mode: host
    command: redis-sentinel /etc/redis/node.conf
    volumes:
      - ./runtime-conf/$p:/etc/redis:Z
EOC
done

echo "volumes:"
for p in 6379 6380 6381; do
    echo "  data-$p:"
done
} > compose.yml

# 5. 启动所有容器
docker compose up -d

# 6. 等待 Redis 和 Sentinel 就绪
for i in $(seq 1 30); do
    if docker exec redis-26379 redis-cli -p 26379 \
        SENTINEL CKQUORUM mymaster 2>/dev/null \
        | grep -q '^OK' \
        && docker exec redis-6379 redis-cli -p 6379 \
        INFO replication 2>/dev/null \
        | grep -q '^connected_slaves:2'; then
        echo "Redis 主从和 Sentinel 已就绪"
        exit 0
    fi
    sleep 2
done

echo "Redis 初始化超时，请检查容器日志"
exit 1
