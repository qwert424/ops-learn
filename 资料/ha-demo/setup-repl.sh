#!/bin/bash
set -euo pipefail

# 仅用于刚刚重建的 MySQL 8.0 实验主从
MP=root123456

# 等待两个容器可以通过 TCP 完成 SQL 查询，最多约 120 秒
for name in mysql-master mysql-slave; do
    ready=0
    for i in $(seq 1 60); do
        if docker exec "$name" mysql -uroot -p"$MP" -h127.0.0.1 \
            -Nse 'SELECT 1' >/dev/null 2>&1; then
            ready=1
            break
        fi
        sleep 2
    done
    if [ "$ready" != 1 ]; then
        echo "$name 未就绪，请检查容器日志" >&2
        exit 1
    fi
done

# 创建复制账号
docker exec mysql-master mysql -uroot -p"$MP" -e "
  CREATE USER IF NOT EXISTS 'repl'@'%' IDENTIFIED BY 'Repl@123456';
  GRANT REPLICATION SLAVE ON *.* TO 'repl'@'%';
  FLUSH PRIVILEGES;"

# 获取主库当前 binlog 位点
status=$(docker exec mysql-master mysql -uroot -p"$MP" -N -e 'SHOW MASTER STATUS')
read -r FILE POS _ <<< "$status"
if [ -z "$FILE" ] || ! [[ "$POS" =~ ^[0-9]+$ ]]; then
    echo "无法获取主库 binlog 位点" >&2
    exit 1
fi

# 配置从库并启动复制
docker exec mysql-slave mysql -uroot -p"$MP" -e "
  STOP REPLICA;
  CHANGE REPLICATION SOURCE TO
    SOURCE_HOST='mysql-master', SOURCE_PORT=3306,
    SOURCE_USER='repl', SOURCE_PASSWORD='Repl@123456',
    SOURCE_LOG_FILE='$FILE', SOURCE_LOG_POS=$POS,
    GET_SOURCE_PUBLIC_KEY=1;
  START REPLICA;"

echo "主从复制已配置，当前位点：$FILE $POS"
