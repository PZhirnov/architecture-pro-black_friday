#!/usr/bin/env bash
# init-cluster.sh — инициализация шардированного кластера MongoDB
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

# Инициализирует RS, если ещё не инициализирован.
# Аргументы: service port rs_id [configsvr:true]
init_rs() {
  local service="$1" port="$2" rs_id="$3" extra="${4:-}"
  echo "  → rs.initiate($rs_id) на $service:$port ..."
  run_mongosh "$service" "$port" <<EOF
try {
  rs.status();
  print("already initialized");
} catch (e) {
  rs.initiate({
    _id: "$rs_id",
    $extra
    members: [
      { _id: 0, host: "${service}:${port}" }
    ]
  });
  print("initiated");
}
EOF
}

# Ждёт, пока в наборе реплик появится PRIMARY (на любом узле).
# Аргументы: service port
wait_for_rs_primary() {
  local service="$1" port="$2"
  echo "  → ждём PRIMARY в RS (через $service:$port) ..."
  for _ in $(seq 1 60); do
    if run_mongosh "$service" "$port" --eval \
      "const s = rs.status(); s.members.some(m => m.stateStr === 'PRIMARY') ? quit(0) : quit(1)" \
      >/dev/null 2>&1; then
      echo "  ✓ PRIMARY найден"
      return 0
    fi
    sleep 1
  done
  echo "  ✗ PRIMARY не появился за 60с" >&2
  return 1
}

# Ждёт, пока mongos увидит шарды
wait_for_mongos() {
  local service="$1" port="$2"
  echo "  → ждём готовности mongos ($service:$port) ..."
  for _ in $(seq 1 30); do
    if run_mongosh "$service" "$port" --eval \
      "db.adminCommand({ ping: 1 }).ok === 1 ? quit(0) : quit(1)" \
      >/dev/null 2>&1; then
      echo "  ✓ mongos готов"
      return 0
    fi
    sleep 1
  done
  echo "  ✗ mongos не готов за 30с" >&2
  return 1
}

# ============================================================
# 1. Config Server Replica Set
# ============================================================
echo "[1/6] Инициализация config server RS (configSrv)..."
run_mongosh configSrv1 27019 <<'EOF'
try {
  rs.status();
  print("configSrv already initialized");
} catch (e) {
  rs.initiate({
    _id: "configSrv",
    configsvr: true,
    members: [
      { _id: 0, host: "configSrv1:27019" },
      { _id: 1, host: "configSrv2:27019" },
      { _id: 2, host: "configSrv3:27019" }
    ]
  });
}
EOF
wait_for_rs_primary configSrv1 27019

# ============================================================
# 2. Shard 1 Replica Set
# ============================================================
echo "[2/6] Инициализация shardRS1..."
run_mongosh shard1-1 27018 <<'EOF'
try {
  rs.status();
  print("shardRS1 already initialized");
} catch (e) {
  rs.initiate({
    _id: "shardRS1",
    members: [
      { _id: 0, host: "shard1-1:27018" },
      { _id: 1, host: "shard1-2:27018" },
      { _id: 2, host: "shard1-3:27018" }
    ]
  });
}
EOF
wait_for_rs_primary shard1-1 27018

# ============================================================
# 3. Shard 2 Replica Set
# ============================================================
echo "[3/6] Инициализация shardRS2..."
run_mongosh shard2-1 27018 <<'EOF'
try {
  rs.status();
  print("shardRS2 already initialized");
} catch (e) {
  rs.initiate({
    _id: "shardRS2",
    members: [
      { _id: 0, host: "shard2-1:27018" },
      { _id: 1, host: "shard2-2:27018" },
      { _id: 2, host: "shard2-3:27018" }
    ]
  });
}
EOF
wait_for_rs_primary shard2-1 27018

# ============================================================
# 4. Добавление шардов в кластер (через mongos)
# ============================================================
echo "[4/6] Добавление шардов через mongos1..."
wait_for_mongos mongos1 27017
run_mongosh mongos1 27017 <<'EOF'
try {
  sh.addShard("shardRS1/shard1-1:27018,shard1-2:27018,shard1-3:27018")
} catch (e) { print("shardRS1: " + e.message) }
try {
  sh.addShard("shardRS2/shard2-1:27018,shard2-2:27018,shard2-3:27018")
} catch (e) { print("shardRS2: " + e.message) }
EOF
sleep 3

# ============================================================
# 5. Шардирование БД и коллекции
# ============================================================
echo "[5/6] Шардирование $DB.$COLL по $SHARD_KEY..."
run_mongosh mongos1 27017 <<EOF
sh.enableSharding("$DB")

const coll = db.getSiblingDB("$DB").getCollection("$COLL")
const hasIdx = coll.getIndexes().some(i => JSON.stringify(i.key).includes("doc_id"))
if (!hasIdx) {
  coll.createIndex({ doc_id: "hashed" })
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
echo "✓ Готово."