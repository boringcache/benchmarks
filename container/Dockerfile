FROM ruby:4.0.10-slim-trixie

ARG BORINGCACHE_VERSION
ARG TARGETARCH

RUN apt-get update \
 && apt-get install --yes --no-install-recommends bash build-essential ca-certificates curl git gnupg unzip xz-utils \
 && install -m 0755 -d /etc/apt/keyrings \
 && curl --fail --silent --show-error --location https://download.docker.com/linux/debian/gpg | gpg --dearmor -o /etc/apt/keyrings/docker.gpg \
 && echo "deb [arch=${TARGETARCH} signed-by=/etc/apt/keyrings/docker.gpg] https://download.docker.com/linux/debian trixie stable" > /etc/apt/sources.list.d/docker.list \
 && apt-get update \
 && apt-get install --yes --no-install-recommends docker-ce-cli docker-buildx-plugin \
 && rm -rf /var/lib/apt/lists/*

RUN curl --fail --silent --show-error --location https://mise.run | MISE_INSTALL_PATH=/usr/local/bin/mise sh

COPY scripts/install-boringcache.sh /tmp/bench/install-boringcache.sh
RUN bash /tmp/bench/install-boringcache.sh "v${BORINGCACHE_VERSION}" /usr/local/bin

ENV PATH=/root/.local/share/mise/shims:$PATH \
    MISE_TRUSTED_CONFIG_PATHS=/work \
    MISE_YES=1

COPY Gemfile Gemfile.lock /tmp/bench/
RUN bundle install --gemfile /tmp/bench/Gemfile

WORKDIR /bench
