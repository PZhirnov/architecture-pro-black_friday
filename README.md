# pymongo-api

!!! ВСЕ КОМАНДЫ ВЫПОЛНЯЮТСЯ В ИТОГОВОЙ ВЕРСИИ РЕШЕНИЯ TASK 4 - см. папку mongo-sharing-cash
!!! ПРИМЕРЫ ПРОВЕРОК И СПОСОБОВ ДИАГНОСТИКИ РЕШЕНИЯ НИЖЕ ПРЕДСТАВЛЕНЫ


## Как запустить

## Запускаем mongodb и приложение из папки mongo-sharding-cache
# Task 4. Кеширование - mongo-sharding-cache


# pymongo-api

## Как запустить

# --- Быстрый способ
```bash
# Перейти в директорию mongo-sharding-cache
# Поднимаем контейнеры и проверяем, что все запустили
docker compose up -d 
# Проводим инициализацию после запуска всех контейнеров
# !!! Инициализация и добавлени данные за 6 шагов происходит. Если что-то не прошло, то см. ниже подробное описание по шагам
./scripts/init-cluster.sh

# Проверяем количество документов на каждом шарде (должно быть по 500 примерно на каждом - итого 1000)
docker compose exec -T mongos1 mongosh --port 27017 somedb --eval "db.helloDoc.getShardDistribution()"

# Переходим в документацию и проверяем запросы
http://localhost:8080/docs/

# Отправить запросы на получение данные из helloDoc
# Убеждаемся, что повторный запрос выполняется мгновенно 
# Проверяем, что в кластере Redis лежит ключ (в течении 60 секунд)
docker compose exec -T redis-master redis-cli -n 0 --scan --pattern "api:*"
```
Решение локальных проблем с доступо к портам:
```bash
# Если нет доступа к 8080 и docker compose не отрабатывает, то проверить, что сейча на нем висит
netstat -ano | findstr :8080
# Если нужно убрать 
taskkill /PID <ваш_PID> /F
```

# --- Подробный вариант 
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


!! Если нужно для перезапуска, то удалить все, включая данне MongoDB
```bash
docker compose down -v
```

# 2) Выполняем инициализацию

ВАЖНО: ЕСЛИ 2.1 не отработает до конца, то использовать п. 2.2 - т.е. ручной режим.
У меня на 1-ом рабочем месте не прошла инициализация до конца, а на локализацию проблемы конкретного рабочего места нет времени. 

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
1) Проверка наличия ключа сразу после запроса (надо успеть за 60 секунд):
```bash
docker compose exec -T redis-master redis-cli -n 0 --scan --pattern "api:*"

# Пример ответа: api:cache::413c4c5b060defe0239317c05edff81a

# Посмотреть все ключи:
docker compose exec -T redis-master redis-cli -n 0 --scan

# Количество ключей в базе
docker compose exec -T redis-master redis-cli -n 0 DBSIZE
# Количесто ключей во всех базах - пример: db0:keys=1,expires=1,avg_ttl=59424,subexpiry=0
docker compose exec -T redis-master redis-cli INFO keyspace

```

```bash
# Войти в контейнер
docker compose exec -it redis-master redis-cli

# Полезные команды для проверок внутри контейнера 
SCAN 0
SCAN 0 MATCH "api:*" COUNT 100
DBSIZE
```


---
Вспомогательные. операции для работы с данными: 
```bash
# Удаление всех документов в коллекции helloDoc
docker compose exec -T mongos1 mongosh --port 27017 somedb --eval "db.helloDoc.deleteMany({})"
# Вывод первых 10-ти записей
docker compose exec -T mongos1 mongosh --port 27017 somedb --eval "db.helloDoc.find().limit(10).toArray()"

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