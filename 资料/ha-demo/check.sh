#!/bin/bash
# 全链路巡检：入口、应用、MySQL、Redis
DEMO_DIR="$(cd "$(dirname "$0")" && pwd)"
source "$DEMO_DIR/.env" || exit 1
: "${NODE1:?请设置 NODE1}" "${NODE2:?请设置 NODE2}" "${NODE3:?请设置 NODE3}" "${VIP:?请设置 VIP}"
MP=root123456

failed=0
ok()  { echo -e "  \e[32m[ OK ]\e[0m $1"; }
bad() { echo -e "  \e[31m[FAIL]\e[0m $1"; failed=1; }

echo "== 入口层 =="
for ip in "$NODE1" "$NODE2"; do
    code=$(curl --noproxy '*' -sk -m 3 -o /dev/null -w "%{http_code}" \
        --resolve "www.example.com:443:$ip" https://www.example.com/health)
    [ "$code" = "200" ] && ok "Nginx $ip" || bad "Nginx $ip（状态码 $code）"
done
code=$(curl --noproxy '*' -sk -m 3 -o /dev/null -w "%{http_code}" \
    --resolve "www.example.com:443:$VIP" https://www.example.com/health)
[ "$code" = "200" ] && ok "VIP 可以访问" || bad "VIP 无法访问（状态码 $code）"

echo "== 应用层 =="
for port in 8081 8082; do
    code=$(curl --noproxy '*' -s -m 3 -o /dev/null -w "%{http_code}" "http://$NODE3:$port/health")
    [ "$code" = "200" ] && ok "应用 端口 $port" || bad "应用 端口 $port（状态码 $code）"
done

echo "== MySQL =="
st=$(docker exec mysql-slave mysql -uroot -p"$MP" -e 'SHOW REPLICA STATUS\G' 2>/dev/null \
    | grep -E 'Replica_(IO|SQL)_Running:' | awk '{print $2}' | tr '\n' ' ')
[ "$st" = "Yes Yes " ] && ok "主从复制正常（I/O 和 SQL 线程都在运行）" || bad "主从复制异常：${st:-无法获取}"

echo "== Redis =="
addr=$(docker exec redis-26379 redis-cli -p 26379 --raw SENTINEL get-master-addr-by-name mymaster 2>/dev/null)
readarray -t master <<< "$addr"
if [ "${#master[@]}" -eq 2 ] && [[ "${master[1]}" =~ ^(6379|6380|6381)$ ]]; then
    ok "哨兵报告的主库：${master[0]}:${master[1]}"
    n=$(docker exec "redis-${master[1]}" redis-cli -h "${master[0]}" -p "${master[1]}" INFO replication 2>/dev/null \
        | tr -d '\r' | awk -F: '/^connected_slaves:/{print $2}')
    if [[ "$n" =~ ^[0-9]+$ ]] && [ "$n" -ge 1 ]; then
        ok "主库已连接的从库数量：$n"
    else
        bad "未检测到已连接的从库"
    fi
else
    bad "无法从哨兵获取主库地址"
fi
exit "$failed"
