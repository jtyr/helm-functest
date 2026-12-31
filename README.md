# helm-functest

Functional tests of Helm charts. Each test suite runs in its own temporary
[K3d](https://k3d.io) cluster, installs releases by
[Helmfile](https://helmfile.readthedocs.io) and checks them by
[Bats](https://bats-core.readthedocs.io) tests.

## Usage

Run the tests of a chart from the root of its repository:

```bash
docker run --rm --network host \
    --user "$(id --user):$(stat --format %g /var/run/docker.sock)" \
    --volume /var/run/docker.sock:/var/run/docker.sock \
    --volume "$PWD:$PWD" \
    --workdir "$PWD" \
    ghcr.io/jtyr/docker/helm-functest:latest charts/mychart
```

The repository must be mounted to the same path as on the host because K3d
passes the paths to the Docker daemon of the host. Access to the Docker socket
gives the container full control of the host, so test only charts you trust.

| Option           | Description                                          |
| ---------------- | ---------------------------------------------------- |
| `--suite <name>` | Run only this suite, even if it's ignored            |
| `--auto`         | Skip the chart if it has no tests or if it's ignored |
| `--list`         | List the selected suites and exit                    |
| `--keep`         | Keep the clusters for debugging                      |

## Tests

The tests are in the `tests/functest` directory of the chart. Each directory
with a `k3d.yaml` file is a suite:

```text
charts/mychart/tests/functest
├── default
│   ├── helmfile.yaml
│   ├── k3d.yaml
│   └── mychart.bats
└── scaled
    ├── .functestignore
    ├── helmfile.yaml
    ├── k3d.yaml
    ├── mychart.bats
    └── values
        └── mychart.yaml
```

- `k3d.yaml` is the [configuration of the
  cluster](https://k3d.io/stable/usage/configfile/). It must contain the name.
- `helmfile.yaml` or `helmfile.yaml.gotmpl` defines the releases to install. It's
  optional.
- `values/<release>.yaml` contains the values of the release. It's optional and
  must be listed in the `helmfile.yaml` file.
- `*.bats` are the tests. The `CHART_DIR` variable contains the path to the
  chart.
- `.functestignore` skips the suite unless it's requested by `--suite`. It can
  contain the reason. Placed directly in `tests/functest`, it skips the whole
  chart in the `--auto` mode.

If one suite is enough, place the files directly into `tests/functest`.

If a suite fails, the remaining suites still run.

See the [test charts](tests/charts) for examples of all these cases.

### Name of the cluster

The `metadata.name` in the `k3d.yaml` file must be unique so clusters of multiple
suites can run or be kept at the same time. It consists of the `functest` prefix,
a short description (e.g. the name of the chart) and the name of the suite if
there is any:

```yaml
apiVersion: k3d.io/v1alpha5
kind: Simple
metadata:
  name: functest-mychart-default
```

K3d allows only 32 characters. If the name is missing or too long, the suite
fails and suggests a name with the description or the suite replaced by a short
hash.

## Helpers

The following libraries are loaded by `bats_load_library functest`:

- [`bats-assert`](https://github.com/bats-core/bats-assert) checks the result of
  a command (e.g. `assert_success`).
- [`bats-detik`](https://github.com/bats-core/bats-detik) checks Kubernetes
  resources by `verify` or, if it can take some time, by `try`. The name of the
  resource is a regular expression.

```bash
@test 'runs two replicas' {
    run verify "there are 2 pods named '^mychart-'"
    assert_success
}
```

There are also these helpers:

| Helper                                            | Description                 |
| ------------------------------------------------- | --------------------------- |
| `retry <seconds> <command>`                       | Repeat until it succeeds    |
| `service_get <service>:<port> [path] [namespace]` | Send a request to a Service |

## Troubleshooting

If a suite fails in the CI (the `CI` variable is set), the state of the cluster
is printed: nodes, releases, workloads, events, and descriptions and logs of
Pods. The logs can contain sensitive data if the tests use any.

Use `--keep` to investigate the cluster locally.

If the API of the cluster keeps disappearing, K3s is probably crashing. Run the
suite with `--keep` and check the log of the `k3d-ft-*-server-0` container. A
common reason is a missing kernel module after a kernel upgrade without a
reboot.

## Development

- `task build` builds the image.
- `task test` runs the unit tests.
- `task test:e2e` builds the image and runs it against the test charts.

## License

MIT
