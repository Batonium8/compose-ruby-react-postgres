FROM ruby:3.3-alpine AS builder 

WORKDIR /src


RUN apk add --no-cache build-base postgresql-dev

COPY Gemfile* ./ 

RUN bundle install

COPY . .


FROM ruby:3.3-alpine

WORKDIR /app

RUN apk add --no-cache libpq 

COPY --from=builder /usr/local/bundle  /usr/local/bundle 

COPY --from=builder /src/Gemfile* ./

COPY --from=builder /src/app.rb .

EXPOSE 4567

CMD ["bundle", "exec", "ruby", "app.rb"]

