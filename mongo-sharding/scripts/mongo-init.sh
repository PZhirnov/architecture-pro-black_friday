#!/bin/bash

###
# Инициализируем бд c 10000 
###

docker compose exec -T mongos1 mongosh --port 27017 <<EOF
use somedb
for (var i = 0; i < 10000; i++) {
    // шардировали по doc_id для корректного разделения по шардам
  db.helloDoc.insertOne({ doc_id: "doc" + i, age: i, name: "ly" + i })
}
EOF
