#!/bin/bash
set -euo pipefail

DEMO_DIR="$(cd "$(dirname "$0")" && pwd)"

cd "$DEMO_DIR/mysql"

echo "正在重建 MySQL 主从..."

docker compose down -v
docker compose up -d

# 执行本项目内的主从复制脚本
bash "$DEMO_DIR/setup-repl.sh"

echo "正在初始化订单数据..."

docker exec mysql-master mysql -uroot -proot123456 -e "
CREATE DATABASE IF NOT EXISTS shop;

CREATE TABLE IF NOT EXISTS shop.orders (
    id INT PRIMARY KEY AUTO_INCREMENT,
    item VARCHAR(50),
    created_at DATETIME DEFAULT CURRENT_TIMESTAMP
);

INSERT INTO shop.orders (item) VALUES
('keyboard'),
('mouse'),
('monitor'),
('headset'),
('webcam');
"

echo "等待订单数据同步到从库..."

for i in $(seq 1 30); do
    count=$(docker exec mysql-slave mysql \
        -uroot -proot123456 -Nse \
        "SELECT COUNT(*) FROM shop.orders;" \
        2>/dev/null || true)

    if [ "$count" = "5" ]; then
        echo "MySQL 订单数据已同步"
        exit 0
    fi

    sleep 2
done

echo "订单数据同步超时，请检查主从复制状态"
exit 1
