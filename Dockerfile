FROM elixir:1.18.3-otp-27-alpine AS build

# git fetches zcashex from GitHub. Nothing else: there is no Node build, and
# every dependency is pure Erlang/Elixir.
RUN apk add --update --no-cache git

# prepare build dir
WORKDIR /app

# install hex + rebar
RUN mix local.hex --force && \
    mix local.rebar --force

# set build ENV
ENV MIX_ENV=prod

COPY mix.exs mix.lock ./
COPY config config
# Endpoint serves the Phoenix and LiveView client JS from the deps with
# gzip: true; phx.digest compresses only our own priv/static.
RUN mix deps.get && \
    gzip -9k deps/phoenix/priv/static/phoenix.min.js \
             deps/phoenix_live_view/priv/static/phoenix_live_view.min.js && \
    mix deps.compile

# The footer shows the commit it was built from (`make docker_build` passes it).
# Set after the deps so a new commit does not rebuild them.
ARG GIT_SHA=dev
ENV GIT_SHA=$GIT_SHA

COPY lib lib
COPY rel rel
COPY priv priv

# priv/static is committed as written; phx.digest adds the hashed copies.
RUN mix phx.digest
RUN mix do release

# prepare release image
FROM alpine:3.21.3 AS app
RUN apk add --no-cache openssl ncurses-libs libstdc++ libgcc

WORKDIR /app

RUN chown nobody:nobody /app

USER nobody:nobody

COPY --from=build --chown=nobody:nobody /app/_build/prod/rel/zcash_explorer ./

ENV HOME=/app

CMD ["bin/zcash_explorer", "start"]
