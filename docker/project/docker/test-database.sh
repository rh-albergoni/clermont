# Runs once, when the database is created: ./clermont test uses a database of its own.
mysql -uroot -p"$MYSQL_ROOT_PASSWORD" -e "CREATE DATABASE \`${MYSQL_DATABASE}_test\`"
