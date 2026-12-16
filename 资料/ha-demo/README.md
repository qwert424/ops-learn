# 第七章综合实战 · Ansible 一键部署版

本项目独立包含第六章的 Ansible 配置、主机清单、Nginx 和 Keepalived Roles、入口 Playbook，以及第七章全部业务部署资料。无需保留 `~/ansible-lab`、`~/mysql-lab` 或 `~/redis-lab/sentinel`，无需手动编写 Playbook 或复制旧 HTTPS 证书。

## 1. 基础环境

- 三台已准备好的 Rocky Linux / RHEL 兼容 Linux 实验虚拟机，网络互通。VIP 与两台入口机器的实验网卡位于同一二层网络；本项目默认使用默认 IPv4 路由网卡及 /24 前缀。如实验网络不同，可在 `inventory.ini` 的对应主机行添加 `keepalived_interface=实际网卡名`，非 /24 网络需修改 `roles/keepalived/templates/keepalived.conf.j2` 的前缀。
- node1 已安装 `ansible-core`、OpenSSL，已配置到三台机器的 SSH 访问；三台机器使用相同普通用户且具备 sudo 权限。无需沿用之前的 Ansible 项目文件。若 sudo 需要密码，Ansible 命令加 `-K`。
- node3 已安装 Docker Engine 和 Docker Compose v2，并启动 Docker，建议至少 4GB RAM；三台机器已有 Python 3、curl、系统软件源可用，镜像和 pip 依赖可下载。
- 实验网络需放通 HTTPS、VRRP（IP 协议 112）及相关后端端口；不得将无认证 Redis 或实验数据库暴露在公网。入口配置将写入 `/etc/nginx/conf.d/proxy.conf`、`/etc/keepalived/keepalived.conf` 和相关文件。原有冲突的 Nginx 配置或故障演练遗留的 `broken.conf` 需要提前处理，不会盲目删除其他配置。
- 旧 MySQL、Redis 容器如占用相同名称或端口，需要先确认、备份并停止/移除旧项目的容器（例如在旧项目目录执行 `sudo docker compose down`，不加 `-v` 保留旧命名卷）。若无旧项目，直接跳过。已有本项目的容器可由初始化脚本重建；web1/web2 会被替换。

**警告：这是隔离教学环境的一键初始化部署。会删除本项目 MySQL/Redis 数据卷并替换 Web 容器，且会修改入口服务配置及 node3 的实验域名解析。请勿在生产环境运行，建议提前创建虚拟机快照。**

## 2. 在 node1 准备资料

将 ZIP 解压至当前用户的家目录，使目录为 `~/ha-demo`（不要多套一层目录）。

```bash
cd ~/ha-demo
vim .env
```

```dotenv
NODE1=192.168.100.11
NODE2=192.168.100.12
NODE3=192.168.100.13
VIP=192.168.100.100
DEPLOY_USER=duyi
```

按实际环境修改 IP 和 SSH 登录用户名，使用 UTF-8、LF 换行及 `KEY=value` 格式；不要重复定义变量。普通用户家目录按 `/home/用户名` 约定。`MYSQL_PORT` 初始不需要配置，Compose 默认使用 3307。

`inventory.ini` 已定义 lb 和 docker 主机组，`group_vars/lab.yml` 读取 `.env`，Nginx 后端地址和 Keepalived VIP 也随之更新。无需再手动修改其他 IP。实验 HTTPS 证书将在 node1 自动生成，私钥不会预置在 ZIP 中。

## 3. 在 node1 一键部署

```bash
ansible all -m ping
ansible-playbook deploy-ha.yml --syntax-check
ansible-playbook deploy-ha.yml
```

如果 sudo 需要密码：`ansible-playbook deploy-ha.yml -K`。

Playbook 首先检查连接和权限，再分发业务资料到 node3 的 `~/ha-demo`，初始化 MySQL、Redis、Web，复用 `site.yml` 部署入口层，最后巡检并通过 VIP 请求订单 5（避免提前缓存订单 1、4）。正常时 PLAY RECAP 无 failed/unreachable；同时检查巡检输出。

## 4. 在 node3 验证和故障演练

```bash
cd ~/ha-demo
sudo docker ps
source .env
curl -sk -i --resolve "www.example.com:443:$VIP" https://www.example.com/orders/1
bash watch.sh
```

预期 10 个容器：mysql-master/slave，redis-6379/6380/6381，redis-26379/26380/26381，web1/web2。首次查询未缓存订单通常 MISS，随后 HIT；应用默认连接宿主机 3307 主库端口，3308 是从库。本实验无 MySQL 自动切换或读写分离。

### MySQL 故障切换（提升从库之后）

```bash
cd ~/ha-demo
sudo sed -i '/^MYSQL_PORT=/d' .env
echo 'MYSQL_PORT=3308' | sudo tee -a .env
sudo docker compose up -d
```

恢复初始实验环境（会清空本项目 MySQL 数据）：

```bash
sudo bash setup-mysql.sh
sudo sed -i 's/^MYSQL_PORT=.*/MYSQL_PORT=3307/' .env
sudo docker compose up -d
```

若同时需要恢复 Redis，则执行 `sudo bash setup-redis.sh`（清空本项目 Redis 数据）。重新执行完整 Playbook 会以 node1 上的 `.env` 为准并重建实验环境，不要将其当作生产故障恢复命令。

### 压力测试与巡检

部署时在 node3 写入 `www.example.com` 到 VIP 的实验解析。若存在旧的重复解析或别名，先清理冲突。必须先确认查询 IPv4 得到实际 VIP，并确认单次请求返回 200，再压测；不得对公网域名发送大量测试请求。

```bash
getent ahostsv4 www.example.com
curl -4 -sk -i https://www.example.com/orders/1
sudo dnf install -y httpd-tools --disablerepo='docker*'
ab -n 1 -c 1 -v 4 https://www.example.com/orders/1
# 确认返回 200 且为本地实验服务后才执行：
ab -n 5000 -c 50 -k https://www.example.com/orders/1
sudo bash check.sh
```

注意 Failed requests 和 Non-2xx responses 都需要关注。`check.sh` 检查两台入口、VIP、应用健康接口、MySQL 复制和 Redis 主从；Playbook 还单独验证真实订单查询。
