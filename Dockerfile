# syntax=docker/dockerfile:1

FROM alpine:3.23 AS download

ARG TARGETARCH

# renovate: datasource=github-releases depName=bats-core/bats-core
ARG BATS_VERSION=v1.14.0
# renovate: datasource=github-releases depName=bats-core/bats-support
ARG BATS_SUPPORT_VERSION=v0.3.0
# renovate: datasource=github-releases depName=bats-core/bats-assert
ARG BATS_ASSERT_VERSION=v2.2.4
# renovate: datasource=github-releases depName=bats-core/bats-detik
ARG BATS_DETIK_VERSION=v1.4.0
# renovate: datasource=github-releases depName=helm/helm
ARG HELM_VERSION=v4.3.3
# renovate: datasource=github-releases depName=helmfile/helmfile
ARG HELMFILE_VERSION=v1.10.0
# renovate: datasource=github-releases depName=k3d-io/k3d
ARG K3D_VERSION=v5.9.0
# renovate: datasource=github-releases depName=kubernetes/kubernetes
ARG KUBECTL_VERSION=v1.38.0

SHELL ["/bin/ash", "-euxo", "pipefail", "-c"]

RUN apk add --no-cache bash curl git

WORKDIR /download

RUN mkdir -p /out/bin /out/lib

RUN file="helm-$HELM_VERSION-linux-$TARGETARCH.tar.gz"; \
    curl -fsSL --remote-name-all "https://get.helm.sh/$file" "https://get.helm.sh/$file.sha256sum"; \
    sha256sum -c "$file.sha256sum"; \
    tar -xzf "$file" -C /out/bin --strip-components 1 "linux-$TARGETARCH/helm"

RUN url="https://github.com/helmfile/helmfile/releases/download/$HELMFILE_VERSION"; \
    file="helmfile_${HELMFILE_VERSION#v}_linux_$TARGETARCH.tar.gz"; \
    curl -fsSL --remote-name-all "$url/$file" "$url/helmfile_${HELMFILE_VERSION#v}_checksums.txt"; \
    grep " $file\$" "helmfile_${HELMFILE_VERSION#v}_checksums.txt" | sha256sum -c; \
    tar -xzf "$file" -C /out/bin helmfile

RUN url="https://github.com/k3d-io/k3d/releases/download/$K3D_VERSION"; \
    curl -fsSL --remote-name-all "$url/k3d-linux-$TARGETARCH" "$url/checksums.txt"; \
    sum="$(grep "k3d-linux-$TARGETARCH\$" checksums.txt | cut -d ' ' -f 1)"; \
    echo "$sum  k3d-linux-$TARGETARCH" | sha256sum -c; \
    install -m 755 "k3d-linux-$TARGETARCH" /out/bin/k3d

RUN url="https://dl.k8s.io/release/$KUBECTL_VERSION/bin/linux/$TARGETARCH"; \
    curl -fsSL --remote-name-all "$url/kubectl" "$url/kubectl.sha256"; \
    echo "$(cat kubectl.sha256)  kubectl" | sha256sum -c; \
    install -m 755 kubectl /out/bin/kubectl

RUN git clone --quiet --depth 1 --branch "$BATS_VERSION" https://github.com/bats-core/bats-core.git; \
    bats-core/install.sh /out/bats; \
    git clone --quiet --depth 1 --branch "$BATS_SUPPORT_VERSION" https://github.com/bats-core/bats-support.git /out/lib/bats-support; \
    git clone --quiet --depth 1 --branch "$BATS_ASSERT_VERSION" https://github.com/bats-core/bats-assert.git /out/lib/bats-assert; \
    git clone --quiet --depth 1 --branch "$BATS_DETIK_VERSION" https://github.com/bats-core/bats-detik.git /out/lib/bats-detik; \
    rm -r /out/lib/*/.git

FROM alpine:3.23

LABEL org.opencontainers.image.description="Functional tests of Helm charts in temporary K3d clusters" \
      org.opencontainers.image.licenses="MIT"

RUN apk add --no-cache bash ca-certificates coreutils curl findutils git grep jq yq-go

COPY --from=download /out/bin /usr/local/bin
COPY --from=download /out/bats /usr/local
COPY --from=download /out/lib /usr/lib/bats
COPY lib/helm-functest /usr/lib/bats/helm-functest
COPY scripts/helm-functest.sh /usr/local/bin/helm-functest

# The K3s version used if the k3d.yaml file doesn't define any
# renovate: datasource=docker depName=rancher/k3s versioning=regex:^v(?<major>\d+)\.(?<minor>\d+)\.(?<patch>\d+)-k3s(?<build>\d+)$
ENV K3S_VERSION=v1.37.4-k3s1

# The home directory must be writable for any user
ENV BATS_LIB_PATH=/usr/lib/bats \
    HOME=/tmp \
    K3S_IMAGE=rancher/k3s:$K3S_VERSION

ENTRYPOINT ["helm-functest"]
