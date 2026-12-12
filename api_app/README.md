# Task 3. Репликация

# pymongo-api


## Как запустить

# 1) Запускаем mongodb и приложение

```shell
docker compose up -d
```
Проверить, что Redis поднялся:
```bash
# Проверить логи (не должно быть FATAL)
docker compose logs redis-sentinel-1 --tail 20

# Проверить, что Sentinel видит master
docker compose exec -T redis-sentinel-1 redis-cli -p 26379 sentinel get-master-addr-by-name mymaster
```


!! Если нужно удалить все, включая данне MongoDB
```bash
docker compose down -v
```

# 2) Выполняем инициализацию

## 2.1 Инииализация с помощью скрипта + добавление тестовых данных в helloDoc - см. вложенный init-cluster.sh в папке scripts
```shell
./scripts/init-cluster.sh
```
 ! После отработки скрипта проверить, что оба роутера видят кластер - см. п.3 раздела 2.2

Статус и количество добавленных документов по шардам можно посмотреть выполнив команду: 
```bash
docker compose exec -it mongos2 mongosh --port 27017 --eval "sh.status()"
```


## 2.2 Ручной режим
```bash
# 1. Config Server Replica Set
docker exec -it configSrv1 mongosh --port 27019 --eval "rs.initiate({_id:'configSrv',configsvr:true,members:[{_id:0,host:'configSrv1:27019'},{_id:1,host:'configSrv2:27019'},{_id:2,host:'configSrv3:27019'}]})"

# 2. Shard 1 Replica Set
docker exec -it shard1-1 mongosh --port 27018 --eval "rs.initiate({_id:'shardRS1',members:[{_id:0,host:'shard1-1:27018'},{_id:1,host:'shard1-2:27018'},{_id:2,host:'shard1-3:27018'}]})"

# 3. Shard 2 Replica Set
docker exec -it shard2-1 mongosh --port 27018 --eval "rs.initiate({_id:'shardRS2',members:[{_id:0,host:'shard2-1:27018'},{_id:1,host:'shard2-2:27018'},{_id:2,host:'shard2-3:27018'}]})"

# 4. Добавление шардов через mongos1
docker exec -it mongos1 mongosh --port 27017 --eval "sh.addShard('shardRS1/shard1-1:27018,shard1-2:27018,shard1-3:27018')"
docker exec -it mongos1 mongosh --port 27017 --eval "sh.addShard('shardRS2/shard2-1:27018,shard2-2:27018,shard2-3:27018')"

# 5. Шардирование БД и коллекции
docker exec -it mongos1 mongosh --port 27017 --eval "sh.enableSharding('somedb')"

# docker exec -it mongos1 mongosh --port 27017 --eval "sh.shardCollection('somedb.users', {user_id: 'hashed'})"

# 5.1 Создание индекса для helloDoc
# Создать индекс (если ещё не создан). Если создан, то вернет ошибку - т.е. пропустить 
docker compose exec -T mongos1 mongosh --port 27017 somedb --eval "db.helloDoc.createIndex({doc_id: 'hashed'})"
# Проверить, что индекс создан
docker compose exec -T mongos1 mongosh --port 27017 somedb --eval "db.helloDoc.getIndexes()"
# Шардировать (через docker compose, единообразно)
docker compose exec -T mongos1 mongosh --port 27017 somedb --eval "sh.shardCollection('somedb.helloDoc', {doc_id: 'hashed'})"

3) Проверка решения 

# Проверяем, что оба роутера видят кластер 
docker compose exec -it mongos1 mongosh --port 27017 --eval "sh.status()"
docker compose exec -it mongos2 mongosh --port 27017 --eval "sh.status()"

4) Заполняем данными
Скрипт для добавления данных в helloDoc переписан на роутер
```shell
./scripts/mongo-init.sh
```
Проверки к п.4:
```bash
# Проверяем общее количество добавленных документов
docker compose exec -T mongos1 mongosh --port 27017 somedb --eval "db.helloDoc.countDocuments()"
# Количество документов на каждом шарде 
docker compose exec -T mongos1 mongosh --port 27017 somedb --eval "db.helloDoc.getShardDistribution()"
```

# 3. Проверка работоспособности Redis

## 3.1 Проверка Master и репликации
```bash
# 1. Проверка Master
docker compose exec -T redis-master redis-cli PING
# Ожидаемо: PONG

# 2. Проверка статуса репликации на Master
docker compose exec -T redis-master redis-cli INFO replication
# Ищите: role:master, connected_slaves:2

# 3. Проверка, что реплика видит мастера
docker compose exec -T redis-replica-1 redis-cli INFO replication
# Ищите: role:slave, master_link_status:up
```

## 3.2 Проверка Sentinel (кто сейчас главный)
```bash
# 1. Спросить Sentinel, кто сейчас Master
docker compose exec -T redis-sentinel-1 redis-cli -p 26379 SENTINEL get-master-addr-by-name mymaster
# Ожидаемо: должны вернуться IP (или имя хоста) и порт, например:
# 1) "redis-master"
# 2) "6379"

# 2. Проверить кворум (что Sentinel'ы видят друг друга)
docker compose exec -T redis-sentinel-1 redis-cli -p 26379 SENTINEL ckquorum mymaster
# Ожидаемо: OK 3 usable Sentinels. Quorum and failover authorization is possible.

# 3. Проверить, что реплики синхронизированы с master
# Проверка на реплике: ищите master_link_status:up
docker compose exec -T redis-replica-1 redis-cli INFO replication

# То же самое на второй реплике
docker compose exec -T redis-replica-2 redis-cli INFO replication

```
Проверка создаваемых ключей в Redis:
```bash
# Войти в контейнер
docker compose exec -it redis-master redis-cli



```



---
Вспомогательные. операции для работы с данными: 
```bash
# Удаление всех документов в коллекции helloDoc
docker compose exec -T mongos1 mongosh --port 27017 somedb --eval "db.helloDoc.deleteMany({})"
# Вывод первых 10-ти записей
docker compose exec -T mongos1 mongosh --port 27017 somedb --eval "db.helloDoc.find().limit(10).toArray()"

```


# 
curl -X 'GET' \
  'http://localhost:8080/' \
  -H 'accept: application/json'

```






## Как проверить

### Если вы запускаете проект на локальной машине

Откройте в браузере http://localhost:8080

### Если вы запускаете проект на предоставленной виртуальной машине

Узнать белый ip виртуальной машины

```shell
curl --silent http://ifconfig.me
```

Откройте в браузере http://<ip виртуальной машины>:8080

## Доступные эндпоинты

Список доступных эндпоинтов, swagger http://<ip виртуальной машины>:8080/docs