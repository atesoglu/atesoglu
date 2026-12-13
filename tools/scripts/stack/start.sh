#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "$(readlink -f -- "${BASH_SOURCE[0]}")")" && pwd -P)"
# shellcheck source-path=SCRIPTDIR
# shellcheck source=../lib/env.sh
source "$SCRIPT_DIR/../lib/env.sh"
# shellcheck source-path=SCRIPTDIR
# shellcheck source=../lib/stack.sh
source "$SCRIPT_DIR/../lib/stack.sh"

# Image tags mirror tools/containers/compose.*.yaml. Dependabot updates the
# Compose files, so mirror any image bump here as well.

require_podman

if [ ! -f "$REPO_ROOT/.env" ]; then
    echo "📋 .env not found. Creating it from .env-sample..."
    cp "$REPO_ROOT/.env-sample" "$REPO_ROOT/.env"
else
    echo "✅ Existing .env detected. Keeping current configuration."
fi

load_env
: "${POSTGRES_USER:?POSTGRES_USER is required in .env}"
: "${POSTGRES_PASSWORD:?POSTGRES_PASSWORD is required in .env}"
: "${POSTGRES_DB:?POSTGRES_DB is required in .env}"
: "${REDIS_PASSWORD:?REDIS_PASSWORD is required in .env}"

ensure_network
ensure_volumes

echo "🚀 Starting infrastructure containers with podman..."
start_container "$POSTGRES_CONTAINER" \
    --label "io.atesoglu.stack=$STACK_NAME" \
    --label "io.atesoglu.service=postgres" \
    --network "$STACK_NETWORK" \
    --network-alias postgres \
    --restart=unless-stopped \
    --memory 1g \
    --publish "127.0.0.1:5432:5432" \
    --env "POSTGRES_USER=${POSTGRES_USER}" \
    --env "POSTGRES_PASSWORD=${POSTGRES_PASSWORD}" \
    --env "POSTGRES_DB=${POSTGRES_DB}" \
    --volume "$POSTGRES_VOLUME:/var/lib/postgresql" \
    --volume "$REPO_ROOT/tools/containers/database/init-postgres.sql:/docker-entrypoint-initdb.d/init-postgres.sql:ro,Z" \
    --health-cmd "pg_isready -U \"\$POSTGRES_USER\" -d \"\$POSTGRES_DB\"" \
    --health-interval 10s \
    --health-timeout 5s \
    --health-retries 10 \
    --health-start-period 10s \
    --pull=missing \
    docker.io/library/postgres:18.6

start_container "$REDIS_CONTAINER" \
    --label "io.atesoglu.stack=$STACK_NAME" \
    --label "io.atesoglu.service=redis" \
    --network "$STACK_NETWORK" \
    --network-alias redis \
    --restart=unless-stopped \
    --memory 512m \
    --publish "127.0.0.1:${REDIS_PORT:-6379}:6379" \
    --env "REDIS_PASSWORD=${REDIS_PASSWORD}" \
    --volume "$REDIS_VOLUME:/data" \
    --health-cmd "redis-cli -a \"\$REDIS_PASSWORD\" ping | grep -q PONG" \
    --health-interval 10s \
    --health-timeout 5s \
    --health-retries 10 \
    --health-start-period 10s \
    --pull=missing \
    docker.io/library/redis:8.10.3 \
    redis-server --save 60 1 --loglevel warning \
    --requirepass "${REDIS_PASSWORD}" \
    --maxmemory 384mb --maxmemory-policy allkeys-lru

start_container "$ELASTICSEARCH_CONTAINER" \
    --label "io.atesoglu.stack=$STACK_NAME" \
    --label "io.atesoglu.service=elasticsearch" \
    --network "$STACK_NETWORK" \
    --network-alias elasticsearch \
    --restart=unless-stopped \
    --memory 2g \
    --publish "127.0.0.1:9200:9200" \
    --env "discovery.type=single-node" \
    --env "ES_JAVA_OPTS=-Xms1g -Xmx1g" \
    --env "xpack.security.enabled=false" \
    --env "http.host=0.0.0.0" \
    --volume "$ELASTICSEARCH_VOLUME:/usr/share/elasticsearch/data" \
    --health-cmd "curl -fsS 'http://localhost:9200/_cluster/health?wait_for_status=yellow&timeout=1s' >/dev/null" \
    --health-interval 10s \
    --health-timeout 5s \
    --health-retries 30 \
    --health-start-period 30s \
    --pull=missing \
    "docker.elastic.co/elasticsearch/elasticsearch:${ELASTIC_VERSION:-9.5.2}"

wait_for_healthy "$POSTGRES_CONTAINER" 60
wait_for_healthy "$REDIS_CONTAINER" 60
wait_for_healthy "$ELASTICSEARCH_CONTAINER" 180

echo "🚀 Starting Kibana..."
start_container "$KIBANA_CONTAINER" \
    --label "io.atesoglu.stack=$STACK_NAME" \
    --label "io.atesoglu.service=kibana" \
    --network "$STACK_NETWORK" \
    --network-alias kibana \
    --restart=unless-stopped \
    --memory 1g \
    --publish "127.0.0.1:5601:5601" \
    --env "ELASTICSEARCH_HOSTS=http://elasticsearch:9200" \
    --health-cmd "curl -fsS http://localhost:5601/api/status >/dev/null" \
    --health-interval 10s \
    --health-timeout 5s \
    --health-retries 30 \
    --health-start-period 60s \
    --pull=missing \
    "docker.elastic.co/kibana/kibana:${ELASTIC_VERSION:-9.5.2}"

wait_for_healthy "$KIBANA_CONTAINER" 180

echo "⚙️  Configuring the Kibana data view..."
"$REPO_ROOT/tools/containers/observability/kibana-setup.sh"

echo "✅ All services are up."
