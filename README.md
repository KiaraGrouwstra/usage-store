# usage store

A central collection of [usage](https://usage.jdx.dev/spec/) specs for command line programs, similar to what [SchemaStore](https://github.com/SchemaStore/schemastore) is for JSON Schema.

A usage spec is a KDL file that describes the flags, arguments, subcommands and environment variables of a program. Tools use it to make shell completions, documentation and man pages, for example `usage generate completion bash <bin> --file <spec>`.

## Use

The specs are in [`specs/`](specs), and on https://kiaragrouwstra.github.io/usage-store/specs/.

[`catalog.json`](catalog.json), also on https://kiaragrouwstra.github.io/usage-store/catalog.json, lists all the specs, with the version of the program and the source of the spec. [`catalog.schema.json`](catalog.schema.json) is the JSON Schema of the catalog.

## Contribute

Each spec is `specs/<bin>.usage.kdl`. The first line is a comment that tells the source of the spec, for example `// from nixpkgs#just 1.40.0`. Prefer specs that a tool makes from the source code of the program, because they are complete and easy to update.

`nix run .#usage-spec -- --help` shows how to make a spec from:

- programs that write their own spec, for example `mise usage`
- Rust programs that use clap or structopt
- Go programs that use cobra or the `flag` package

For example:

```sh
nix run .#usage-spec -- native hk hk usage
nix run .#usage-spec -- clap just just src/main.rs 'if env::var_os("JUST_COMPLETE")' '<just::Arguments as clap::CommandFactory>::command()'
nix run .#catalog > catalog.json
```

The specs of clap programs contain the environment variables of the flags (`env=`), which `clap_usage` does not write.

Before you send a pull request, run `nix flake check`. The checks make sure that:

- the names of the specs are correct
- the first line of each spec tells its source
- `usage lint` accepts each spec
- `catalog.json` agrees with the specs
- the Nix and shell files have the correct format (`nix fmt`)

## Related

- [env-spec store](https://github.com/KiaraGrouwstra/env-spec-store) makes [@env-spec](https://varlock.dev/env-spec) schemas from the environment variables of these specs.

## License

[Apache-2.0](LICENSE)
