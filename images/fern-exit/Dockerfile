FROM golang:1.26.12-alpine@sha256:4d2cf55d41880773be5cf6ad35fbdd53d3555d44e476a7892594482eac973bbe AS build
RUN apk add --no-cache git
WORKDIR /src
# Includes GHSA-qwrf-gfpj-qvj6's fix. Keep the tag so Go stamps --version.
ADD --keep-git-dir=true --checksum=b464c02dc079a541730affa3912dc1252618478f https://github.com/stripe/smokescreen.git#v1.0.1 .
RUN --network=none CGO_ENABLED=0 go build -mod=vendor -trimpath -tags smokescreen_no_prometheus -ldflags='-s -w' -o /smokescreen .

FROM scratch AS smokescreen
COPY --from=build /smokescreen /smokescreen
USER 65532:65532
ENTRYPOINT ["/smokescreen"]

FROM alpine:3.23@sha256:469c9ea410b9215eaee7976ba6c0639039b444be8e5d638f7abbada189971eb2 AS wireguard
# Preserve only the pod-granted NET_ADMIN across exec as a non-root user.
RUN apk add --no-cache wireguard-tools-wg=1.0.20250521-r1 iproute2-minimal nftables setpriv libcap-setcap && \
    setcap cap_net_admin=ep /bin/setpriv
COPY --chmod=0555 wireguard.sh /wireguard.sh
USER 65532:65532
ENTRYPOINT ["/bin/setpriv", "--inh-caps=+net_admin", "--ambient-caps=+net_admin", "/wireguard.sh"]
