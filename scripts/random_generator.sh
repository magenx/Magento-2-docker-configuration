#!/bin/bash

# # ---------------------------------------------------------------------------------------------------------------------#
# Generate passwords before deployment
# # ---------------------------------------------------------------------------------------------------------------------#


sed -i '0,/## generated passwords for services/!d' .env.secrets

for SERVICE in VALKEY RABBITMQ MARIADB MARIADB_ROOT PACKISTRY_DB
do
PASSWORD=$(head -c 500 /dev/urandom | tr -dc 'a-zA-Z0-9%&?' | fold -w 32 | head -n 1)
echo "${SERVICE}_PASSWORD='${PASSWORD}'" >> .env.secrets
done

for THIS in ADMIN
do
RANDOM_PATH=$(head -c 500 /dev/urandom | tr -dc 'a-zA-Z0-9' | fold -w 6 | head -n 1)
echo "${THIS}_PATH='${THIS,,}_${RANDOM_PATH}'" >> .env.secrets
done

# Packistry (profile packistry): laravel APP_KEY, 32 random bytes
echo "PACKISTRY_APP_KEY='base64:$(head -c 32 /dev/urandom | base64)'" >> .env.secrets

echo "PROFILER=$(head -c 500 /dev/urandom | tr -dc 'a-zA-Z0-9' | fold -w 12 | head -n 1)" >> .env.secrets

chmod 600 .env.secrets
