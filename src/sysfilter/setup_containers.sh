#!/bin/bash

echo "[+] Killing any local services hogging ports (Nginx/Bind)..."
sudo systemctl stop nginx 2>/dev/null
sudo systemctl stop bind9 2>/dev/null

echo "[+] Starting containers..."
sudo docker compose down
sudo docker compose up -d

echo "[+] Waiting 20s for containers to fully initialize..."
sleep 20

# We handle them individually now because they use different managers
echo "[+] Installing debug symbols in nginx-container..."
sudo docker exec -u 0 nginx-container apt-get update
sudo docker exec -u 0 nginx-container apt-get install -y nginx-dbgsym || echo "Nginx symbols fail"

echo "[+] Installing debug symbols in bind9-container..."
sudo docker exec -u 0 bind9-container apt-get update
sudo docker exec -u 0 bind9-container apt-get install -y bind9-dbgsym || echo "Bind9 symbols fail"

echo "[+] Installing debug symbols in mysql-container (using microdnf)..."
# MySQL 8.0 official image uses Oracle Linux/microdnf
sudo docker exec -u 0 mysql-container microdnf update -y
sudo docker exec -u 0 mysql-container microdnf install -y mysql-community-server-debug || echo "MySQL symbols fail"

echo "------------------------------------------------"
echo "[+] Status Check:"
sudo docker ps --format "table {{.Names}}\t{{.Status}}"