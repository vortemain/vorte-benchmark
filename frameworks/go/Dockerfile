FROM golang:1.23-alpine AS builder

WORKDIR /build
COPY go.mod go.sum* ./
COPY main.go .
RUN CGO_ENABLED=0 go build -ldflags="-s -w" -o /server main.go

FROM alpine:3.20

COPY --from=builder /server /server
EXPOSE 8002

CMD ["/server"]
