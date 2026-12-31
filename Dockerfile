# ---------------------------------------------------------------------------
# ReproRun crate runner, environment template "R 4.5.1 + data.table + fixest".
#
# The runner IS the environment: Blind SANE starts one container, so a crate
# cannot bring its own image. The crate names a template; this image provides
# exactly one (RR_ENVIRONMENT) and refuses crates that ask for another.
# Base and packages as in docker/Dockerfile.analysis of the pilot.
# ---------------------------------------------------------------------------
FROM rocker/r-ver:4.5.1@sha256:03b023fbf7b1b24ac1bb8b2ac5fd7e15a767e67b40ff50c155e328110981c2aa

ENV LC_ALL=C \
    LANG=C \
    TZ=UTC \
    HOME=/tmp \
    RR_ENVIRONMENT=reprorun/r-4.5.1-fixest@0.1 \
    RR_RUNNER_VERSION=0.1.1

RUN apt-get update && apt-get install -y --no-install-recommends \
        ca-certificates \
        curl \
        jq \
        make \
    && rm -rf /var/lib/apt/lists/*

RUN install2.r --error --skipinstalled data.table fixest \
    && rm -rf /tmp/downloaded_packages

COPY run-crate.sh PROFILE.md /runner/
CMD ["sh", "/runner/run-crate.sh"]
