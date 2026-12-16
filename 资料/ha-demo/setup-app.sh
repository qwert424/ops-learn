#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")"

# 检查统一配置文件
source ./.env
: "${NODE3:?请在 .env 中设置 NODE3}"
export NODE3

# 构建应用镜像
docker compose build web1

# 清理之前的 whoami 或演示应用容器
for name in web1 web2; do
    if docker inspect "$name" >/dev/null 2>&1; then
        docker rm -f "$name"
    fi
done

# 初始化时恢复已存在的端口配置，保留其他 .env 内容
sed -i 's/^MYSQL_PORT=.*/MYSQL_PORT=3307/' .env
# sed -i 可能重建文件；保留原有文件所有者（GNU sed 默认保留）。
MYSQL_PORT=3307 docker compose up -d
docker compose ps
