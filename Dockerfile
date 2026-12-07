ARG DEBIAN_FRONTEND=noninteractive

# Pinned by digest; Dependabot (docker ecosystem) bumps these.
FROM ghcr.io/astral-sh/uv:0.13.13@sha256:b22461f453ec935bce4a4c3f81f6a0b108868936a28d19ba268187a561bb27af AS uv

# Stage 1: base OS + system packages
FROM debian:bookworm-slim@sha256:734a72b3d6142a71993b4bc580ca01d8ca687f77a2c422d96a961d3376b179bc AS base

ARG DEBIAN_FRONTEND
ARG NODE_MAJOR=22

RUN apt-get update && apt-get install -y --no-install-recommends \
    ca-certificates \
    curl \
    gnupg \
    && curl -fsSL https://deb.nodesource.com/gpgkey/nodesource-repo.gpg.key -o /tmp/nodesource.key \
    # exactly one primary key, and it must be NodeSource's
    && [ "$(gpg --show-keys --with-colons /tmp/nodesource.key | awk -F: '/^pub/{getline; print $10}')" \
         = "6F71F525282841EEDAF851B42F59B5F99B1BE0B4" ] \
    && gpg --dearmor -o /etc/apt/keyrings/nodesource.gpg /tmp/nodesource.key \
    && rm /tmp/nodesource.key \
    && echo "deb [signed-by=/etc/apt/keyrings/nodesource.gpg] https://deb.nodesource.com/node_${NODE_MAJOR}.x nodistro main" \
       > /etc/apt/sources.list.d/nodesource.list \
    && apt-get update && apt-get install -y --no-install-recommends \
    nodejs \
    gcc \
    g++ \
    make \
    libc-dev \
    libpixman-1-0 \
    libsdl2-2.0-0 \
    libsndio7.0 \
    imagemagick \
    python3-dev \
    libffi-dev \
    libssl-dev \
    zlib1g-dev \
    libbz2-dev \
    libreadline-dev \
    libsqlite3-dev \
    libncurses5-dev \
    xz-utils \
    tk-dev \
    && rm -rf /var/lib/apt/lists/*

# Stage 2: install uv + pebble-tool
FROM base AS pebble-install

ARG PEBBLE_TOOL_VERSION
ARG PEBBLE_PYTHON_VERSION=3.13

ENV UV_TOOL_DIR=/opt/uv-tools
ENV PATH="/opt/uv-tools/pebble-tool/bin:/root/.local/bin:${PATH}"

COPY --from=uv /uv /uvx /usr/local/bin/

# Create non-root user
RUN useradd -m -u 1000 -s /bin/bash pebble
RUN mkdir -p /opt/uv-tools && chown pebble:pebble /opt/uv-tools
RUN mkdir -p /work && chown pebble:pebble /work

USER pebble
ENV HOME=/home/pebble
ENV UV_TOOL_DIR=/opt/uv-tools
ENV PATH="/opt/uv-tools/pebble-tool/bin:/home/pebble/.local/bin:${PATH}"

# Install pebble-tool via uv
RUN if [ -n "$PEBBLE_TOOL_VERSION" ]; then \
      uv tool install "pebble-tool==${PEBBLE_TOOL_VERSION}" --with pip --python "${PEBBLE_PYTHON_VERSION}"; \
    else \
      uv tool install pebble-tool --with pip --python "${PEBBLE_PYTHON_VERSION}"; \
    fi \
    && pebble --version \
    && python3 -m pip --version

# Stage 3: install Pebble SDK (large layer — ARM toolchain + SDK headers)
FROM pebble-install AS sdk-install

ARG PEBBLE_SDK_VERSION

ENV PEBBLE_HOME=/home/pebble/.pebble-sdk

# Opt out of analytics before any SDK command
RUN mkdir -p "${PEBBLE_HOME}" \
    && printf '{"analytics": false}\n' > "${PEBBLE_HOME}/NO_TRACKING"

# Install SDK (downloads arm-none-eabi toolchain + SDK resources)
RUN if [ -n "$PEBBLE_SDK_VERSION" ]; then \
      pebble sdk install "${PEBBLE_SDK_VERSION}"; \
    else \
      pebble sdk install latest; \
    fi \
    && pebble sdk list

# Stage 4: final image
FROM sdk-install AS final

ARG PEBBLE_TOOL_VERSION
ARG PEBBLE_SDK_VERSION

LABEL org.opencontainers.image.source="https://github.com/gregolsky/docker-pebble-sdk" \
      org.opencontainers.image.description="Maintained Docker image for Pebble watch development — uv + pebble-tool + Pebble SDK" \
      org.opencontainers.image.licenses="Apache-2.0" \
      io.pebble.tool.version="${PEBBLE_TOOL_VERSION}" \
      io.pebble.sdk.version="${PEBBLE_SDK_VERSION}"

ENV SDL_VIDEODRIVER=dummy \
    SDL_AUDIODRIVER=dummy \
    PEBBLE_HOME=/home/pebble/.pebble-sdk \
    UV_TOOL_DIR=/opt/uv-tools \
    PATH="/opt/uv-tools/pebble-tool/bin:/home/pebble/.local/bin:${PATH}"

WORKDIR /work

COPY --chown=pebble:pebble scripts/entrypoint.sh /usr/local/bin/entrypoint.sh
RUN chmod +x /usr/local/bin/entrypoint.sh

ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]
CMD ["pebble", "build"]
