import json
import os
import socket

import pymysql
from flask import Flask, jsonify
from redis.sentinel import Sentinel

APP_NAME = os.getenv("APP_NAME", socket.gethostname())
MYSQL_HOST = os.environ["MYSQL_HOST"]
REDIS_HOST = os.environ["REDIS_HOST"]
MYSQL_PORT = int(os.getenv("MYSQL_PORT", "3307"))
MYSQL_PASSWORD = os.getenv("MYSQL_PASSWORD", "root123456")
CACHE_TTL = int(os.getenv("CACHE_TTL", "60"))

SENTINELS = [
    (REDIS_HOST, 26379),
    (REDIS_HOST, 26380),
    (REDIS_HOST, 26381),
]

app = Flask(__name__)
sentinel = Sentinel(SENTINELS, socket_timeout=0.5)
redis_client = sentinel.master_for(
    "mymaster",
    socket_timeout=0.5,
    decode_responses=True
)


def respond(data, cache_status, status=200):
    body = dict(data)
    body["served_by"] = APP_NAME
    resp = jsonify(body)
    resp.status_code = status
    resp.headers["X-App"] = APP_NAME
    resp.headers["X-Cache"] = cache_status
    return resp


def query_db(order_id):
    conn = pymysql.connect(
        host=MYSQL_HOST,
        port=MYSQL_PORT,
        user="root",
        password=MYSQL_PASSWORD,
        database="shop",
        connect_timeout=2,
        read_timeout=3,
        cursorclass=pymysql.cursors.DictCursor
    )
    try:
        with conn.cursor() as cur:
            cur.execute(
                "SELECT id, item FROM orders WHERE id = %s",
                (order_id,)
            )
            return cur.fetchone()
    finally:
        conn.close()


@app.route("/health")
def health():
    return "ok", 200, {"X-App": APP_NAME}


@app.route("/orders/<int:order_id>")
def get_order(order_id):
    key = f"order:{order_id}"
    cache = redis_client
    status = "BYPASS"

    # 1. 查询 Redis 缓存
    try:
        cached = cache.get(key)
        if cached is not None:
            return respond(json.loads(cached), "HIT")
        status = "MISS"
    except Exception:
        cache = None

    # 2. 查询 MySQL 数据库
    try:
        row = query_db(order_id)
    except Exception:
        return respond({"error": "database unavailable"}, status, 503)

    if row is None:
        return respond({"error": "not found"}, status, 404)

    # 3. 将查询结果写回缓存
    if cache is not None:
        try:
            cache.set(key, json.dumps(row), ex=CACHE_TTL)
        except Exception:
            pass

    return respond(row, status)
