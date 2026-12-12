#!/usr/bin/env bash
# init-cluster.sh — инициализация шардированного кластера MongoDB
# Схема: 1 config server (RS из 1 члена), 2 шарда (RS из 1 члена), 2 mongos
# Использование: ./init-cluster.sh
# Требует: docker compose, запущенные контейнеры (docker compose up -d)

set -euo pipefail

DB="somedb"
COLL="helloDoc"
SHARD_KEY='{ doc_id: "hashed" }'
DOCS=1000

# ---------- helpers ----------
run_mongosh() {
  local service="$1"; shift
  local port="$1"; shift
  docker compose exec -T "$service" mongosh --port "$port" --quiet "$@"
}

wait_for_rs_primary() {
  local service="$1" port="$2"
  echo "  → ждём PRIMARY на $service:$port ..."
  for _ in $(seq 1 30); do
    if run_mongosh "$service" "$port" --eval \
      "db.hello().isWritablePrimary ? quit(0) : quit(1)" >/dev/null 2>&1; then
      return 0
    fi
    sleep 1
  done
  echo "  ✗ $service не стал PRIMARY за 30с" >&2
  return 1
}

# ============================================================
# 1. Config Server Replica Set (1 член — требование MongoDB 3.4+)
# ============================================================
echo "[1/6] Инициализация config server RS (configSrv, 1 узел)..."
run_mongosh configSrv1 27019 <<'EOF'
try {
  rs.initiate({
    _id: "configSrv",
    configsvr: true,
    members: [{ _id: 0, host: "configSrv1:27019" }]
  })
} catch (e) { print("rs.initiate configSrv: " + e.message) }
EOF
wait_for_rs_primary configSrv1 27019

# ============================================================
# 2. Shard 1 Replica Set (1 член)
# ============================================================
echo "[2/6] Инициализация shardRS1 (1 узел)..."
run_mongosh shard1-1 27018 <<'EOF'
try {
  rs.initiate({
    _id: "shardRS1",
    members: [{ _id: 0, host: "shard1-1:27018" }]
  })
} catch (e) { print("rs.initiate shardRS1: " + e.message) }
EOF
wait_for_rs_primary shard1-1 27018

# ============================================================
# 3. Shard 2 Replica Set (1 член)
# ============================================================
echo "[3/6] Инициализация shardRS2 (1 узел)..."
run_mongosh shard2-1 27018 <<'EOF'
try {
  rs.initiate({
    _id: "shardRS2",
    members: [{ _id: 0, host: "shard2-1:27018" }]
  })
} catch (e) { print("rs.initiate shardRS2: " + e.message) }
EOF
wait_for_rs_primary shard2-1 27018

# ============================================================
# 4. Добавление шардов в кластер (через mongos, С префиксом RS)
# ============================================================
echo "[4/6] Добавление шардов через mongos1..."
run_mongosh mongos1 27017 <<'EOF'
try {
  sh.addShard("shardRS1/shard1-1:27018")
} catch (e) { print("shardRS1: " + e.message) }
try {
  sh.addShard("shardRS2/shard2-1:27018")
} catch (e) { print("shardRS2: " + e.message) }
EOF

# Дать mongos время увидеть топологию
sleep 3

# ============================================================
# 5. Шардирование БД и коллекции
# ============================================================
echo "[5/6] Шардирование $DB.$COLL по $SHARD_KEY..."
run_mongosh mongos1 27017 <<EOF
sh.enableSharding("$DB")

// индекс под шард-ключ (обязателен для непустой коллекции)
const idx = db.getSiblingDB("$DB").getCollection("$COLL").getIndexes()
  .some(i => JSON.stringify(i.key).includes("doc_id"));
if (!idx) {
  db.getSiblingDB("$DB").getCollection("$COLL").createIndex({ doc_id: "hashed" })
}

try {
  sh.shardCollection("$DB.$COLL", $SHARD_KEY)
} catch (e) { print("shardCollection: " + e.message) }
EOF

# ============================================================
# 6. Вставка тестовых данных + проверка распределения
# ============================================================
echo "[6/6] Вставка $DOCS документов в $DB.$COLL..."
run_mongosh mongos1 27017 "$DB" <<EOF
const batchSize = 100
let batch = []
for (let i = 0; i < $DOCS; i++) {
  batch.push({ doc_id: "doc" + i, age: i, name: "ly" + i })
  if (batch.length === batchSize) { db.$COLL.insertMany(batch); batch = [] }
}
if (batch.length) db.$COLL.insertMany(batch)
print("inserted total: " + db.$COLL.countDocuments())
EOF

echo ""
echo "=== Распределение $DB.$COLL по шардам ==="
run_mongosh mongos1 27017 "$DB" --eval "db.$COLL.getShardDistribution()"

echo ""
echo "=== Проверка через каждый шард (countDocuments) ==="
for s in shard1-1 shard2-1; do
  echo -n "  $s: "
  run_mongosh "$s" 27018 "$DB" --eval "db.$COLL.countDocuments()" 2>/dev/null || echo "n/a"
done

echo ""
echo "=== Проверка через mongos2 (топология синхронизирована) ==="
run_mongosh mongos2 27017 "$DB" --eval "db.$COLL.countDocuments()"

echo ""
echo "=== Список шардов (с RS-префиксом) ==="
run_mongosh mongos1 27017 --eval "db.adminCommand({listShards:1}).shards.forEach(s => print('  ' + s._id + ' → ' + s.host))"

echo ""
echo "✓ Готово."