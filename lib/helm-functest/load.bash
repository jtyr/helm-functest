# shellcheck shell=bash

# Helpers for the functional tests. Load them by:
#
#   bats_load_library helm-functest

bats_load_library bats-support
bats_load_library bats-assert

# The released bats-detik can't be loaded by bats_load_library yet
detik_path="$(dirname "${BASH_SOURCE[0]}")/../bats-detik/lib"
# shellcheck source=/dev/null
source "$detik_path/utils.bash"
# shellcheck source=/dev/null
source "$detik_path/detik.bash"

# Client used by bats-detik
export DETIK_CLIENT_NAME='kubectl'

# Repeat a command until it succeeds:
#
#   retry <seconds> <command> [<argument>...]
function retry() {
    local timeout=$1
    local start=$SECONDS
    local output

    shift

    until output=$("$@" 2>&1); do
        if ((SECONDS - start >= timeout)); then
            echo "Command failed for $timeout seconds: $*" >&2
            echo "$output" >&2
            return 1
        fi

        sleep 1
    done

    echo "$output"
}

# Send a GET request to a Service through the Kubernetes API and print the
# response. Fails if the response is an error:
#
#   service_get <service>:<port> [<path>] [<namespace>]
function service_get() {
    local path=${2:-/}

    kubectl get --raw "/api/v1/namespaces/${3:-default}/services/$1/proxy/${path#/}"
}
