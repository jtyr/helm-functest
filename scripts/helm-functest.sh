#!/usr/bin/env bash

set -euo pipefail

# Location of the functional tests in the chart
TESTS_DIR='tests/functest'

# Names of the clusters
NAME_PREFIX='functest-'
NAME_LIMIT=32

function usage() {
    cat << 'END'
Run functional tests of a Helm chart in a temporary K3d cluster.

Usage: helm-functest [options] <chart directory>

Options:
  --suite <name>  Run only this suite, even if it's ignored
  --auto          Skip the chart if it has no tests or if it's ignored
  --list          List the selected suites and exit
  --keep          Keep the clusters for debugging
  --help          Show this help
END
}

# Print a message to STDERR, as a workflow annotation when running in GitHub.
function msg() {
    local level=$1
    local text=$2

    if [[ -n ${GITHUB_ACTIONS:-} && $level != 'info' ]]; then
        echo "::$level::$text" >&2
    else
        echo "${level^^}: $text" >&2
    fi
}

function fail() {
    msg error "$1"
    exit 1
}

# Print the directories of all suites, `.` if the chart has only one.
function find_suites() {
    local file
    local suites=()

    for file in "$tests_path"/*/k3d.yaml; do
        [[ -f $file ]] && suites+=("$(basename "$(dirname "$file")")")
    done

    if [[ -f $tests_path/k3d.yaml ]]; then
        if [[ ${#suites[@]} -gt 0 ]]; then
            msg warning "Suites of $chart are not used because there is $TESTS_DIR/k3d.yaml: ${suites[*]}"
        fi

        echo '.'
    elif [[ ${#suites[@]} -gt 0 ]]; then
        printf '%s\n' "${suites[@]}"
    fi
}

# Check if the directory is ignored and report the reason if there is any.
function is_ignored() {
    local dir=$1
    local name=$2
    local reason

    if [[ ! -f $dir/.functestignore ]]; then
        return 1
    fi

    reason=$(grep --invert-match --extended-regexp '^\s*(#|$)' "$dir/.functestignore" | xargs --null || true)
    msg notice "Skipping $name${reason:+: ${reason%$'\n'}}"
}

# Print the suites to run.
function select_suites() {
    local suite suites

    suites=$(find_suites)

    if [[ -n $selected ]]; then
        if [[ $selected == '.' ]] || ! grep --quiet --line-regexp --fixed-strings "$selected" <<< "$suites"; then
            fail "Suite $selected not found in $chart."
        fi

        echo "$selected"
        return
    elif [[ -z $suites ]]; then
        if [[ $auto == 'true' ]]; then
            msg notice "No functional tests found in $chart."
            return
        fi

        fail "No functional tests found in $chart."
    elif [[ $auto == 'true' ]] && is_ignored "$tests_path" "$chart"; then
        return
    fi

    while read -r suite; do
        if [[ $suite == '.' ]] || ! is_ignored "$tests_path/$suite" "$chart/$suite"; then
            echo "$suite"
        fi
    done <<< "$suites"
}

# Print a name which fits into the limit of K3d. The suite and, if it's not
# enough, the description is replaced by its hash.
function suggest_name() {
    local description=$1
    local suite=${2#.}
    local suffix=${suite:+-$suite}
    local name

    for name in \
        "$description$suffix" \
        "$description${suite:+-$(short_hash "$suite")}" \
        "$(short_hash "$description")$suffix" \
        "$(short_hash "$description")${suite:+-$(short_hash "$suite")}"; do
        if [[ $((${#NAME_PREFIX} + ${#name})) -le $NAME_LIMIT ]]; then
            break
        fi
    done

    echo "$NAME_PREFIX$name"
}

function short_hash() {
    sha256sum <<< "$1" | cut --characters 1-6
}

# Print the name of the cluster from the K3d configuration.
function read_name() {
    local config=$1
    local suite=$2
    local name

    name=$(yq '.metadata.name // ""' "$config") || return 1

    if [[ ${#name} -gt $NAME_LIMIT || ! $name =~ ^${NAME_PREFIX}[a-z0-9]([a-z0-9-]*[a-z0-9])?$ ]]; then
        msg error "The metadata.name in $config must start with $NAME_PREFIX and have max. $NAME_LIMIT characters. Suggested name: $(suggest_name "$chart" "$suite")"
        return 1
    elif grep --quiet --line-regexp --fixed-strings "$name" "$tmp_dir/names"; then
        msg error "The metadata.name in $config is already used by another suite: $name"
        return 1
    fi

    echo "$name" | tee --append "$tmp_dir/names"
}

# K3d doesn't wait until the cluster is really usable.
function wait_for_cluster() {
    local timeout=${READY_TIMEOUT:-120}
    local start=$SECONDS

    until kubectl get --raw /readyz > /dev/null 2>&1 &&
        kubectl wait --for condition=Ready nodes --all --timeout 5s > /dev/null 2>&1 &&
        kubectl get serviceaccount default > /dev/null 2>&1; do
        if ((SECONDS - start >= timeout)); then
            msg error "Cluster is not ready after $timeout seconds."
            return 1
        fi

        sleep 1
    done
}

function create_cluster() {
    local cluster=$1
    local config=$2
    # Don't evict Pods if the disk of the host is almost full
    local eviction='--kubelet-arg=eviction-hard=imagefs.available<1%,nodefs.available<1%'
    local args=(
        --config "$config"
        --wait
        --timeout "${CLUSTER_TIMEOUT:-180s}"
        --kubeconfig-update-default=false
        --kubeconfig-switch-context=false
        --k3s-arg "$eviction@server:*"
    )

    if [[ $(yq '.agents // 0' "$config") -gt 0 ]]; then
        args+=(--k3s-arg "$eviction@agent:*")
    fi

    if [[ -n ${K3S_IMAGE:-} && $(yq '.image // ""' "$config") == '' ]]; then
        args+=(--image "$K3S_IMAGE")
    fi

    k3d cluster delete "$cluster" > /dev/null 2>&1 || true
    k3d cluster create "$cluster" "${args[@]}" || return 1
    k3d kubeconfig get "$cluster" > "$KUBECONFIG" || return 1
    chmod 600 "$KUBECONFIG"
    wait_for_cluster
}

function delete_cluster() {
    if [[ -z ${cluster:-} ]]; then
        return
    elif [[ $keep == 'true' ]]; then
        msg info "Keeping the cluster $cluster:"
        msg info "- Use it by: export KUBECONFIG=\$(k3d kubeconfig write $cluster)"
        msg info "- Delete it by: k3d cluster delete $cluster"
    else
        k3d cluster delete "$cluster"
    fi

    cluster=''
}

# Print the output of a command as a collapsed group when running in GitHub.
function print_group() {
    local title=$1

    shift
    echo "${GITHUB_ACTIONS:+::group::}$title"
    # Never read the input of the caller
    "$@" < /dev/null 2>&1 || true
    [[ -z ${GITHUB_ACTIONS:-} ]] || echo '::endgroup::'
}

# Print the state of the cluster to help to find out why the suite failed. The
# cluster can't be investigated later when running in the CI.
function print_debug() {
    local namespace pod ready

    if [[ -z ${CI:-} ]]; then
        msg info 'Use the --keep option to investigate the cluster.'
        return
    fi

    print_group 'Nodes' kubectl get nodes --output wide
    print_group 'Helm releases' helm list --all-namespaces
    print_group 'Workloads' kubectl get all --all-namespaces --output wide
    print_group 'Events' kubectl get events --all-namespaces --sort-by .metadata.creationTimestamp \
        --field-selector metadata.namespace!=kube-system
    print_group 'Warnings of the system' kubectl get events --namespace kube-system --sort-by .metadata.creationTimestamp \
        --field-selector type=Warning

    # Pods of the tested releases and all Pods which are not ready
    kubectl get pods --all-namespaces --output json |
        jq --raw-output '.items[] |
            any(.status.conditions[]?; .type == "Ready" and .status == "True") as $ready |
            select(.metadata.namespace != "kube-system" or ($ready or .status.phase == "Succeeded" | not)) |
            "\(.metadata.namespace) \(.metadata.name) \($ready)"' |
        while read -r namespace pod ready; do
            if [[ $ready != 'true' ]]; then
                print_group "Pod $namespace/$pod" kubectl describe pod --namespace "$namespace" "$pod"
                print_group "Previous logs of $namespace/$pod" kubectl logs --namespace "$namespace" "$pod" --all-containers --prefix --previous --tail 100
            fi

            print_group "Logs of $namespace/$pod" kubectl logs --namespace "$namespace" "$pod" --all-containers --prefix --tail 100
        done || true
}

# Install everything defined in the Helmfile. It's optional.
function install_releases() {
    local file

    for file in helmfile.yaml helmfile.yaml.gotmpl; do
        if [[ -f $file ]] && grep --quiet --extended-regexp '^\s*[^#[:space:]]' "$file"; then
            helmfile --file "$file" sync --wait || return 1
        fi
    done
}

# Called in a condition where Bash ignores the errexit option so all errors must
# be handled explicitly.
function run_suite() {
    local dir=$1
    local files=()
    local status=0

    cd "$dir" || return 1

    shopt -s nullglob
    files=(*.bats)
    shopt -u nullglob

    if [[ ${#files[@]} -eq 0 ]]; then
        msg error "No Bats tests found in $dir."
        return 1
    fi

    create_cluster "$cluster" "$dir/k3d.yaml" || return 1
    install_releases || status=1

    if [[ $status -eq 0 ]]; then
        bats --print-output-on-failure --timing "${files[@]}" || status=1
    fi

    if [[ $status -ne 0 ]]; then
        print_debug
    fi

    return "$status"
}

function main() {
    local suite suites name start status
    local failed=0
    local list=false

    auto=false
    keep=false
    selected=''
    chart_path=''

    while [[ $# -gt 0 ]]; do
        case $1 in
            --auto) auto=true ;;
            --keep) keep=true ;;
            --list) list=true ;;
            --suite)
                [[ -n ${2:-} ]] || fail 'Option --suite requires a name.'
                selected=$2
                shift
                ;;
            --help)
                usage
                exit
                ;;
            -*) fail "Unknown option $1." ;;
            *)
                [[ -z $chart_path ]] || fail 'Only one chart can be tested.'
                chart_path=$1
                ;;
        esac
        shift
    done

    if [[ -z $chart_path ]]; then
        usage >&2
        exit 1
    elif [[ ! -f $chart_path/Chart.yaml ]]; then
        fail "No Chart.yaml found in $chart_path."
    fi

    chart_path=$(realpath "$chart_path")
    chart=$(basename "$chart_path")
    tests_path="$chart_path/$TESTS_DIR"
    suites=$(select_suites)

    if [[ $list == 'true' || -z $suites ]]; then
        [[ -z $suites ]] || echo "$suites"
        exit
    fi

    tmp_dir=$(mktemp --directory)
    cluster=''
    touch "$tmp_dir/names"
    trap 'delete_cluster; rm --recursive --force "$tmp_dir"' EXIT

    export CHART_DIR=$chart_path
    export KUBECONFIG="$tmp_dir/kubeconfig"

    while read -r suite <&3; do
        name=$chart
        [[ $suite == '.' ]] || name="$chart/$suite"

        msg info "Testing $name"
        start=$SECONDS
        status='passed'

        # A failure of one suite must not prevent the others from running
        if ! cluster=$(read_name "$tests_path/$suite/k3d.yaml" "$suite") || ! (run_suite "$(realpath "$tests_path/$suite")"); then
            status='failed'
            failed=$((failed + 1))
        fi

        delete_cluster
        echo "$name $status ($((SECONDS - start)) s)" >> "$tmp_dir/results"
    done 3<<< "$suites"

    echo '--- Results'
    cat "$tmp_dir/results"

    if [[ $failed -gt 0 ]]; then
        fail "Functional tests of $chart failed."
    fi
}

if [[ ${BASH_SOURCE[0]} == "$0" ]]; then
    main "$@"
fi
