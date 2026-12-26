#!/usr/bin/env bash
set -euo pipefail

RED="\033[1;91m"
GREEN="\033[1;92m"
YELLOW="\033[1;93m"
BLUE="\033[1;94m"
NC="\033[0m"

log_warn() { echo -e "${YELLOW}⚠ [WARN]${NC} $*"; }
log_error() { echo -e "${RED}✗ [ERROR]${NC} $*" >&2; }
log_success() { echo -e "${GREEN}✓ [SUCCESS]${NC} $*"; }
log_action() { echo -e "${BLUE}➜ [ACTION]${NC} $*"; }

usage() {
    echo "Usage: $(basename "$0") [-y|--yes]"
    echo "Removes the containers, networks and images of the compose project in the current directory, and asks before deleting its volumes."
    echo "With --yes nothing is asked and the volumes are deleted too."
}

assume_yes=false
case "${1:-}" in
    "") ;;
    -y|--yes) assume_yes=true ;;
    -h|--help) usage; exit 0 ;;
    *) usage >&2; exit 2 ;;
esac

if ! config=$(docker compose --profile "*" config); then
    log_error "No usable compose project in $PWD"
    exit 1
fi
project=$(sed -n 's/^name: //p' <<< "$config" | head -n 1)
filter="label=com.docker.compose.project=${project}"

log_warn "Compose project '${project}' will be removed:"
echo
docker ps -a --filter "$filter" --format 'container  {{.Names}}' | sed 's|^|  |'
docker volume ls --filter "$filter" --format 'volume     {{.Name}}' | sed 's|^|  |'
docker network ls --filter "$filter" --format 'network    {{.Name}}' | sed 's|^|  |'
docker compose --profile "*" config --images | sort -u | sed 's/^/  image      /'
echo

down_args=(--volumes)
if ! $assume_yes; then
    read -r -p "Type 'yes' to continue: " answer || answer=""
    [ "$answer" = "yes" ] || { echo "Cancelled, nothing was removed."; exit 1; }
    read -r -p "Also delete its volumes and all their data? Type 'yes' to delete, anything else keeps them: " answer || answer=""
    [ "$answer" = "yes" ] || down_args=()
fi

log_action "Removing '${project}'..."
docker compose --profile "*" down "${down_args[@]}" --rmi all --remove-orphans --timeout 30
if [ ${#down_args[@]} -gt 0 ]; then
    log_success "'${project}' removed, including its volumes"
else
    log_success "'${project}' removed, volumes kept"
fi
