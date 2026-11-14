# macaw's session container, customized from apu's own (.devcontainer/ in apu).
# It runs CI's toolchain: Elixir 1.20.4 on OTP 29.0.5 on Debian bookworm, the
# non-slim twin of .gitlab-ci.yml's ELIXIR_IMAGE, so a session builds and tests
# what the pipeline does. (apu's is trixie.) The container is made afresh from
# this image on every open, so anything a session needs installed belongs here,
# not in a shell inside the container.
FROM hexpm/elixir:1.20.4-erlang-29.0.5-debian-bookworm-20260824

ENV LANG=C.UTF-8 \
    LC_ALL=C.UTF-8

# The host's ~/.local/bin is mounted read-only as tooling (claude, glab, ...).
# It goes last, so the image's own tools win: some of its entries are
# wrappers around host paths that are not mounted (inotifywait, aws).
ENV PATH="${PATH}:/home/dco/.local/bin"
# A login shell rebuilds PATH from /etc/profile; add it back there too.
RUN echo 'case ":$PATH:" in *:/home/dco/.local/bin:*) ;; *) PATH="$PATH:/home/dco/.local/bin" ;; esac' \
        > /etc/profile.d/local-bin.sh

# build-essential: lazy_html's NIF builds from source when no precompiled
# binary fits. The rest: day-to-day tooling. Unlike apu's, no sqlite3 (macaw
# has no database) and no inotify-tools (it watches no files).
RUN apt-get update \
    && apt-get install -y --no-install-recommends \
        build-essential \
        ca-certificates \
        curl \
        git \
        jq \
        less \
        openssh-client \
        procps \
        ripgrep \
        sudo \
    && rm -rf /var/lib/apt/lists/*

# The host user, so what the container writes to the project is theirs: the
# host's docker runs rootful, and a root container would leave _build and
# deps owned by root. apu mounts the session's home at /home/dco.
ARG USERNAME=dco
ARG USER_UID=1000
ARG USER_GID=1000
RUN groupadd --gid "$USER_GID" "$USERNAME" \
    && useradd --uid "$USER_UID" --gid "$USER_GID" --no-create-home \
        --home-dir "/home/$USERNAME" --shell /bin/bash "$USERNAME" \
    && echo "$USERNAME ALL=(ALL) NOPASSWD:ALL" > "/etc/sudoers.d/$USERNAME" \
    && chmod 0440 "/etc/sudoers.d/$USERNAME"
