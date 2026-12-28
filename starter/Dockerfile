FROM ruby:3.3-slim-bookworm@sha256:744c94e7385039298982293fbca6c837213440f3e9e684bd7449c37feafbfa82
RUN apt-get update -qq && apt-get install -y --no-install-recommends build-essential libpq-dev postgresql-client && rm -rf /var/lib/apt/lists/*
WORKDIR /app
ENV BUNDLE_PATH=/usr/local/bundle RAILS_ENV=development
COPY Gemfile Gemfile.lock ./
RUN bundle install --jobs 4 --retry 3
COPY . .
