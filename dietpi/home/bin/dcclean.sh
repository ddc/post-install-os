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
    echo "Removes every container, volume, image, network and build cache from Docker."
}

assume_yes=false
case "${1:-}" in
    "") ;;
    -y|--yes) assume_yes=true ;;
    -h|--help) usage; exit 0 ;;
    *) usage >&2; exit 2 ;;
esac

if ! $assume_yes; then
    log_warn "This deletes EVERYTHING in Docker on $(hostname), including all data."
    read -r -p "Are you sure? Type 'yes' to see what will be removed: " answer || answer=""
    [ "$answer" = "yes" ] || { echo "Cancelled, nothing was removed."; exit 1; }
    echo
fi

if ! docker info >/dev/null 2>&1; then
    log_error "Cannot reach Docker"
    exit 1
fi

log_warn "EVERYTHING in Docker on $(hostname) will be removed, including all data:"
echo
docker ps -a --format 'container  {{.Names}} ({{.State}})' | sed 's|^|  |'
docker volume ls --format 'volume     {{.Name}}' | sed 's|^|  |'
docker network ls --filter type=custom --format 'network    {{.Name}}' | sed 's|^|  |'
docker images --format 'image      {{.Repository}}:{{.Tag}}' | sed 's|^|  |'
echo

if ! $assume_yes; then
    read -r -p "Type 'yes' to continue: " answer || answer=""
    [ "$answer" = "yes" ] || { echo "Cancelled, nothing was removed."; exit 1; }
fi

mapfile -t containers < <(docker ps -aq)
if [ ${#containers[@]} -gt 0 ]; then
    log_action "Removing containers..."
    docker rm -f "${containers[@]}" >/dev/null
fi

log_action "Removing volumes..."
docker volume prune -af

log_action "Removing images, networks and build cache..."
docker system prune -af

echo
docker system df
echo
log_success "Docker is empty"
