.PHONY: dev check build
dev:
	go tool mygo dev
check:
	@test -z "$$(gofmt -l .)" || (gofmt -l .; exit 1)
	go vet ./...
	go tool mygo vet
	go test -race ./...
build:
	go tool mygo build
