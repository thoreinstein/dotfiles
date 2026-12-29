{ pkgs, ... }:
{
  # Go tools that used to be `go install`ed by hand.
  home.packages = with pkgs; [
    buf
    cobra-cli
    delve
    ginkgo
    go-enum
    go-licenses
    go-migrate
    go-mockery
    go-tools # staticcheck
    gocyclo
    gofumpt
    golangci-lint
    golines
    gomodifytags
    gopls
    goreleaser
    gotests
    gotestsum
    gotools # goimports, callgraph, gonew
    govulncheck
    iferr
    impl
    mockgen
    protoc-gen-go
    protoc-gen-go-grpc
    reftools # fillswitch
    richgo
    sqlc
    templ
  ];
}
