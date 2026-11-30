FROM srsp/ansible:2.22.0 AS build

# Fall back to bookworm when Microsoft's azure-cli repository does not yet publish
# the base image's Debian suite (HTTP 404); fail on any other unexpected status.
RUN apt-get update && \
    DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
        binutils ca-certificates curl gnupg lsb-release && \
    mkdir -p /etc/apt/keyrings && \
    curl -fsSL https://packages.microsoft.com/keys/microsoft.asc | gpg --dearmor -o /etc/apt/keyrings/microsoft.gpg && \
    chmod go+r /etc/apt/keyrings/microsoft.gpg && \
    AZ_DIST=$(lsb_release -cs) && \
    status=$(curl -sSL -o /dev/null -w '%{http_code}' "https://packages.microsoft.com/repos/azure-cli/dists/${AZ_DIST}/Release") && \
    if [ "$status" = "404" ]; then AZ_DIST=bookworm; elif [ "$status" != "200" ]; then echo "Unexpected HTTP $status for azure-cli suite ${AZ_DIST}" >&2; exit 1; fi && \
    printf 'Types: deb\nURIs: https://packages.microsoft.com/repos/azure-cli/\nSuites: %s\nComponents: main\nArchitectures: %s\nSigned-by: /etc/apt/keyrings/microsoft.gpg\n' \
        "$AZ_DIST" "$(dpkg --print-architecture)" > /etc/apt/sources.list.d/azure-cli.sources && \
    curl -1sLf 'https://artifacts-cli.infisical.com/setup.deb.sh' | bash && \
    apt-get update && \
    DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends azure-cli infisical

# Go preserves .gopclntab and build-id notes when stripped; /opt/az bytecode is ~285 MiB.
# Without precompiled bytecode, Python 3.14 emits SyntaxWarnings from upstream Azure SDK
# modules on import; /usr/bin/az uses python3 -I, which ignores PYTHONWARNINGS.
RUN strip --strip-all /usr/bin/infisical && \
    find /opt/az -name '__pycache__' -exec rm -rf {} + && \
    find /opt/az -type f -name '*.pyc' -delete && \
    sed -i 's/-Im azure\.cli/-I -Wignore::SyntaxWarning -m azure.cli/' /usr/bin/az && \
    grep -qF -- '-Wignore::SyntaxWarning' /usr/bin/az

FROM srsp/ansible:2.22.0

COPY --from=build /usr/bin/az /usr/bin/az
COPY --from=build /usr/bin/infisical /usr/bin/infisical
COPY --from=build /opt/az/ /opt/az/

ENV SSL_CERT_DIR=/etc/ssl/certs

# /usr/bin/az runs python3 -I (ignoring PYTHONDONTWRITEBYTECODE) and spawns a
# background telemetry uploader unless disabled, so clean /opt/az bytecode after.
RUN tmp=$(mktemp -d) \
    && HOME="$tmp" AZURE_CORE_COLLECT_TELEMETRY=false az version \
    && HOME="$tmp" infisical --version \
    && find /opt/az -name '__pycache__' -exec rm -rf {} + \
    && rm -rf "$tmp"

CMD ["/bin/sh"]
