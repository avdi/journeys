# Development image for the journeys gem and its example Rails apps.
# RUBY_VERSION must match .ruby-version; .devcontainer/oncreate fails on drift.
ARG RUBY_VERSION=3.4.13
FROM ruby:${RUBY_VERSION}-bookworm

RUN apt-get update \
 && apt-get install -y --no-install-recommends libsqlite3-dev sqlite3 less ripgrep \
 && rm -rf /var/lib/apt/lists/*

ARG USER_UID=1000
RUN groupadd --gid "$USER_UID" user \
 && useradd --uid "$USER_UID" --gid "$USER_UID" --create-home --shell /bin/bash user \
 && install -d -o user -g user /home/user/gems

USER user
ENV GEM_HOME=/home/user/gems \
    BUNDLE_APP_CONFIG=/home/user/gems/.bundle-config \
    PATH=/home/user/gems/bin:$PATH

CMD ["sleep", "infinity"]
