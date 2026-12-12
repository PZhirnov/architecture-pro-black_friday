#!/bin/bash

###
# Инициализируем бд
###

docker compose exec -T mongos1 mongosh --port 27017 <<EOF
use somedb
for (var i = 0; i < 100000; i++) {
    // шардировали по doc_id
  db.helloDoc.insertOne({ doc_id: "doc" + i, age: i, name: "ly" + i })
}
EOF
