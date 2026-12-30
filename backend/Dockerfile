FROM golang:1.26-alpine AS build
WORKDIR /src
COPY go.mod go.sum ./
RUN go mod download
COPY *.go schema.sql seed.json ./
RUN CGO_ENABLED=0 go build -trimpath -ldflags="-s -w" -o /potok .

FROM scratch
COPY --from=build /potok /potok
COPY --from=build /etc/ssl/certs/ca-certificates.crt /etc/ssl/certs/ca-certificates.crt
USER 10001:10001
ENV HOST=0.0.0.0 PORT=3000 REQUIRE_DATABASE=true
EXPOSE 3000
ENTRYPOINT ["/potok"]
