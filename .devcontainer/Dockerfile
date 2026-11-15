# macaw's session container, customized from apu's own (.devcontainer/ in apu).
# It runs CI's toolchain: Elixir 1.20.4 on OTP 29.0.5 on Debian bookworm, the
# non-slim twin of .gitlab-ci.yml's ELIXIR_IMAGE, so a session builds and tests
# what the pipeline does. (apu's is trixie.) The container is made afresh from
# this image on every open, so anything a session needs installed belongs here,
# not in a shell inside the container.
FROM hexpm/elixir:1.20.4-erlang-29.0.5-debian-bookworm-20260824

ENV LANG=C.UTF-8 \
    LC_ALL=C.UTF-8

# apu gives a session the host's tooling (claude, glab, ...) and names it in
# APU_TOOLING, which it puts on its agents' PATH itself. A login shell rebuilds
# PATH from /etc/profile, so add it there too, last, so the image's own tools
# win. Nothing here names the host or its user.
RUN echo '[ -n "${APU_TOOLING-}" ] && case ":$PATH:" in *":$APU_TOOLING:"*) ;; *) PATH="$PATH:$APU_TOOLING" ;; esac' \
        > /etc/profile.d/apu-tooling.sh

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

# The container's own user, macaw, never the host's: the image carries no one's
# name. What it writes to the project is still the host user's, because apu (and
# VS Code on Linux) gives this user the host user's uid and gid at each start
# (updateRemoteUserUID). 1000 is the default for a runner that doesn't.
ARG USERNAME=macaw
ARG USER_UID=1000
ARG USER_GID=1000
RUN groupadd --gid "$USER_GID" "$USERNAME" \
    && useradd --uid "$USER_UID" --gid "$USER_GID" --create-home \
        --home-dir "/home/$USERNAME" --shell /bin/bash "$USERNAME" \
    && echo "$USERNAME ALL=(ALL) NOPASSWD:ALL" > "/etc/sudoers.d/$USERNAME" \
    && chmod 0440 "/etc/sudoers.d/$USERNAME"
