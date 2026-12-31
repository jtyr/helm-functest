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
    ghcr.io/jtyr/docker/helm-functest/helm-functest:latest charts/mychart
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
    └── mychart.bats
```

- `k3d.yaml` is the configuration of the cluster. It can be empty.
- `helmfile.yaml` or `helmfile.yaml.gotmpl` defines the releases to install. It's
  optional.
- `*.bats` are the tests. The `CHART_DIR` variable contains the path to the
  chart.
- `.functestignore` skips the suite unless it's requested by `--suite`. It can
  contain the reason. Placed directly in `tests/functest`, it skips the whole
  chart in the `--auto` mode.

If one suite is enough, place the files directly into `tests/functest`.

See the [example chart](examples/charts/hello).

## Helpers

Load the helpers together with `bats-support` and `bats-assert` by
`bats_load_library helm-functest`:

| Helper                                              | Description                  |
| --------------------------------------------------- | ---------------------------- |
| `retry <seconds> <command>`                         | Repeat until it succeeds     |
| `wait_rollout <kind>/<name> [namespace] [seconds]`  | Wait for a workload          |
| `service_get <service>:<port> [path] [namespace]`   | Send a request to a Service  |

## Troubleshooting

If the API of the cluster keeps disappearing, K3s is probably crashing. Run the
suite with `--keep` and check the log of the `k3d-ft-*-server-0` container. A
common reason is a missing kernel module after a kernel upgrade without a
reboot.

## Development

- `task build` builds the image.
- `task test` runs the unit tests.
- `task functest` runs the functional tests of the example chart.

## License

MIT
