#!/usr/bin/env bash

set -e

GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

FTL_DB="/etc/pihole/pihole-FTL.db"

echo -e "${GREEN}Pi-hole History Wipe Script${NC}"
echo ""

if ! docker ps --format '{{.Names}}' | grep -qx pihole; then
    echo -e "${YELLOW}Error: Pi-hole container is not running${NC}"
    echo "Start it with: docker compose up -d"
    exit 1
fi

echo -e "${YELLOW}This permanently deletes the query log, statistics and learned client names.${NC}"
echo "Blocklists, groups and settings are kept. DNS drops briefly during the restart."
read -r -p "Continue? [y/N] " answer || true
if [[ ! "$answer" =~ ^[Yy]$ ]]; then
    echo "Cancelled, nothing was changed."
    exit 0
fi

echo -e "${GREEN}Deleting query history...${NC}"
docker exec pihole rm -f "$FTL_DB" "$FTL_DB-wal" "$FTL_DB-shm"

echo -e "${GREEN}Restarting Pi-hole...${NC}"
docker restart pihole >/dev/null

echo -e "${YELLOW}Waiting for Pi-hole to answer DNS...${NC}"
for i in $(seq 1 30); do
    if [ -n "$(docker exec pihole dig +short +time=2 +tries=1 pi.hole @127.0.0.1 2>/dev/null)" ]; then
        echo -e "${GREEN}Done! History wiped and Pi-hole is answering DNS.${NC}"
        exit 0
    fi
    if [ "$i" -lt 30 ]; then
        sleep 2
    fi
done

echo -e "${YELLOW}Warning: history was wiped, but Pi-hole is not answering DNS yet${NC}"
echo "Check it with: docker logs pihole"
exit 1
