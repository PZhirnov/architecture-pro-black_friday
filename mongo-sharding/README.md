# Task 2. Шардирование

Допущение к исходному решению: 
В современных версиях MongoDB (начиная с 3.2/3.4) архитектура шардирования требует, чтобы каждый шард был Replica Set . Это жёсткое требование.
Т.е. учитывается, что mongod (Флаг --shardsvr) является частью шардированного кластера. Без флага --replSet MongoDB не будет запускать такой узел, потому что не может обеспечить необходимые механизмы репликации и отказоустойчивости, которые теперь считаются обязательными для шардов.
Решение для сдачи 2-ой задачи -добавить флаг --replSet для шардов в docker-compose:
```yaml
...
shard1-1:
    container_name: shard1-1
    image: dh-mirror.gitverse.ru/mongo:latest
    # Добавляем --replSet обратно. Имя может быть любым, например shardRS1
    command: mongod --shardsvr --replSet shardRS1 --port 27018 --bind_ip_all
    volumes:
      - shard1-1_data:/data/db
...
```

# pymongo-api


## Как запустить

# 1) Запускаем mongodb и приложение

```shell
docker compose up -d
```
!! Если нужно удалить все, включая данне MongoDB
```bash
docker compose down -v
```

# 2) Выполняем инициализацию и добавление тестовых данных

## 2.1 Инииализация с помощью скрипта + добавление тестовых данных в helloDoc - см. вложенный init-cluster.sh в папке scripts
```shell
./scripts/init-cluster.sh
```
 ! После отработки скрипта проверить, что оба роутера видят кластер

Статус и количество добавленных документов по шардам можно посмотреть выполнив команду: 
```bash
docker compose exec -it mongos2 mongosh --port 27017 --eval "sh.status()"
```


## 2.2 Ручной режим
```bash
# 1. Проверить, что контейнеры запущены 
docker compose ps

# 2. Инициализация Config Server (RS из 1 члена)
docker compose exec -T configSrv1 mongosh --port 27019 --quiet --eval "rs.initiate({_id:'configSrv',configsvr:true,members:[{_id:0,host:'configSrv1:27019'}]})"

# 3. Инициализация шардов
docker compose exec -T shard1-1 mongosh --port 27018 --quiet --eval "rs.initiate({_id:'shardRS1',members:[{_id:0,host:'shard1-1:27018'}]})"
docker compose exec -T shard2-1 mongosh --port 27018 --quiet --eval "rs.initiate({_id:'shardRS2',members:[{_id:0,host:'shard2-1:27018'}]})"
# Ожидаемо: { ok: 1 }.

# Проверить, что primary доступен на запись:
docker compose exec -T configSrv1 mongosh --port 27019 --quiet --eval "db.hello().isWritablePrimary"
docker compose exec -T shard1-1 mongosh --port 27018 --quiet --eval "db.hello().isWritablePrimary"
docker compose exec -T shard2-1 mongosh --port 27018 --quiet --eval "db.hello().isWritablePrimary" 

# 4. Добавить шарды в кластер
docker compose exec -T mongos1 mongosh --port 27017 --quiet --eval "sh.addShard('shardRS1/shard1-1:27018')"
docker compose exec -T mongos1 mongosh --port 27017 --quiet --eval "sh.addShard('shardRS2/shard2-1:27018')"

# 5. Проверить список шардов
docker compose exec -T mongos1 mongosh --port 27017 --quiet --eval "db.adminCommand({listShards:1}).shards.forEach(s=>print(s._id+' -> '+s.host))"

# 6. Проверить распределение
docker compose exec -T mongos1 mongosh --port 27017 somedb --quiet --eval "db.helloDoc.getShardDistribution()"


# 7. Включить шардирование БД somedb
docker compose exec -T mongos1 mongosh --port 27017 --quiet --eval "sh.enableSharding('somedb')"

# 8. Сощдание индекса под шард-ключ
# Добавлен индекст для helloDoc по полю doc_id
docker compose exec -T mongos1 mongosh --port 27017 somedb --quiet --eval "db.helloDoc.createIndex({doc_id:'hashed'})"
# Проверка:
docker compose exec -T mongos1 mongosh --port 27017 somedb --quiet --eval "db.helloDoc.getIndexes()"

# 9. Шардирование коллекции helloDoc
docker compose exec -T mongos1 mongosh --port 27017 --quiet --eval "sh.shardCollection('somedb.helloDoc',{doc_id:'hashed'})"
```


Проверки:
```bash
# Статус кластера
docker compose exec -T mongos1 mongosh --port 27017 --quiet --eval "sh.status()"

# Проверяем общее количество добавленных документов
docker compose exec -T mongos1 mongosh --port 27017 somedb --eval "db.helloDoc.countDocuments()"
# Количество документов на каждом шарде 
docker compose exec -T mongos1 mongosh --port 27017 somedb --eval "db.helloDoc.getShardDistribution()"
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