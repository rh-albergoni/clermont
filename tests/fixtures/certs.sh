#!/bin/sh
# certs.sh folder: test CA, a certificate for "localhost"/127.0.0.1 and another for "other.example"
set -e
cd "$1"
openssl req -x509 -newkey rsa:2048 -nodes -keyout ca.key -out ca.pem -days 2 -subj "/CN=Test CA" 2>/dev/null
for n in localhost other; do
  openssl req -newkey rsa:2048 -nodes -keyout $n.key -out $n.csr -subj "/CN=$n" 2>/dev/null
  if [ $n = localhost ]; then echo "subjectAltName=DNS:localhost,IP:127.0.0.1" > $n.ext; else echo "subjectAltName=DNS:other.example" > $n.ext; fi
  openssl x509 -req -in $n.csr -CA ca.pem -CAkey ca.key -CAcreateserial -out $n.pem -days 2 -extfile $n.ext 2>/dev/null
  cat $n.pem $n.key > $n-all.pem
done
