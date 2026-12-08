#!/usr/bin/env bash
show_help() {
  cat >&2 <<'HELP'
Make `specs/<program>.usage.kdl` of the usage store from the command line
definition of a program.

<package> is a Nix installable, for example `github:ngi-nix/forge#pkgs.garage`,
or an attribute of the nixpkgs of the usage store, for example `just`.

  usage-spec native <package> <program> <argument>...
      Programs that write their usage spec, for example `mise usage`. The
      command runs <program> of <package> with the arguments.

  usage-spec clap <package> <program> <file> <line> <command> [<prepare>]
      Rust programs that use clap 4. The command adds `clap_usage`, and puts
      code before the first line of <file> that contains <line>. The code
      writes the spec of the Rust expression <command>, of type
      `clap::Command`, and stops the program.

  usage-spec structopt <package> <program> <file> <line> <command> [<prepare>]
      Rust programs that use structopt, or clap 2. The command adds a
      function to <file>, and puts code before the first line of <file> that
      contains <line>. The code writes the spec of the Rust expression
      <command>, of type `structopt::clap::App`, and stops the program.

  usage-spec cobra <package> <program> <directory> <command> [<prepare>]
      Go programs that use cobra. The command adds the cobra integration of
      `usage` and a file in the Go package <directory>. The `init` function of
      that file writes the spec of the Go expression <command>, of type
      `*cobra.Command`, and stops the program.

  usage-spec flag [--subcommand-required] <package> <program> {<file> <line> <flagset> <commands>}... [<prepare>]
      Go programs that use the package `flag` of the standard library. For
      each group of 4 arguments, the command adds a file in the Go package of
      <file>, and puts code before the first line of <file> that contains
      <line>. The code writes the spec of the flags of the Go expression
      <flagset>, of type `*flag.FlagSet`, and stops the program. <commands>
      is the subcommand of <flagset>, as words separated by spaces, or empty
      for the flags of the program. The program gets <commands> as
      arguments. The spec contains the flags of all the groups. Use more
      groups when the program parses the flags of its subcommands in
      different flag sets. The program builds in the directory of the
      first <file>. With `--subcommand-required`, the spec requires a
      subcommand in the program and in each command above <commands>. Use
      it when the program stops without a subcommand. The spec cannot get
      this from the source, because the program gets its subcommand from
      the arguments that are not flags.

The source is `<package>.src`. The program builds in `nix develop <package>`,
after the shell command <prepare> runs in the source, for example to make files
that the build of the package makes. In a virtual Cargo workspace, <prepare>
must go to the crate of the program, for example
`cd cli && export CARGO_TARGET_DIR=$PWD/target`.

The first line of `<program>.usage.kdl` records the command and the version of
the package.
HELP
  exit 1
}

[ "$#" -ge 1 ] || show_help
quote() {
  if [[ $1 =~ ^[A-Za-z0-9_./:=,+-]+$ ]]; then
    printf '%s' "$1"
  else
    printf "'%s'" "${1//\'/\'\\\'\'}"
  fi
}
command_line=usage-spec
for argument in "$@"; do
  command_line+=" $(quote "$argument")"
done
kind=$1
subcommand_required=false
if [ "$kind" = flag ] && [ "${2:-}" = --subcommand-required ]; then
  subcommand_required=true
  set -- "$kind" "${@:3}"
fi
case $kind in
clap | structopt) [ "$#" -eq 6 ] || [ "$#" -eq 7 ] || show_help ;;
cobra) [ "$#" -eq 5 ] || [ "$#" -eq 6 ] || show_help ;;
native) [ "$#" -ge 3 ] || show_help ;;
flag) [ "$#" -ge 7 ] && [ $((($# - 3) % 4)) -le 1 ] || show_help ;;
*) show_help ;;
esac
store=$(git rev-parse --show-toplevel)
case $2 in
*#*) package=$2 name=$2 ;;
*) package="$store#$2" name="nixpkgs#$2" ;;
esac
program=$3
output=$store/specs

work=$(mktemp --directory)
trap 'chmod --recursive u+w "$work"; rm --recursive --force "$work"' EXIT

if [ "$kind" != native ]; then
  src=$(nix build "$package.src" --no-link --print-out-paths)
  if [ -d "$src" ]; then
    cp --recursive --no-preserve=mode "$src" "$work/src"
  else
    mkdir "$work/src"
    tar --extract --file "$src" --directory "$work/src" --strip-components=1
    chmod --recursive u+w "$work/src"
  fi
fi
spec=$work/$program.usage.kdl

# write_flag_spec <directory> <go package> adds the Go function
# `writeUsageSpec` to the Go package in <directory> of the source.
write_flag_spec() {
  # The package `flag` has no subcommands. Thus, the spec puts the flags in
  # the subcommand <commands>.
  cat >"$work/src/$1/zz_usage_spec.go" <<GO
package $2

import (
	"flag"
	"os"
	"strconv"
	"strings"
)

// writeUsageSpec writes the usage spec of the flags of set, in the
// subcommand commands, to the file \$USAGE_SPEC and stops the program. If
// \$USAGE_SPEC_COMMANDS is not commands, it does nothing.
func writeUsageSpec(set *flag.FlagSet, commands string) {
	path := os.Getenv("USAGE_SPEC")
	if path == "" || os.Getenv("USAGE_SPEC_COMMANDS") != commands {
		return
	}
	var spec strings.Builder
	indent := ""
	words := strings.Fields(commands)
	for i, command := range words {
		spec.WriteString(indent + "cmd " + strconv.Quote(command))
		if $subcommand_required && i < len(words)-1 {
			spec.WriteString(" subcommand_required=#true")
		}
		spec.WriteString(" {\n")
		indent += "    "
	}
	set.VisitAll(func(f *flag.Flag) {
		// The package accepts one or two dashes. usage requires one dash
		// for a name of one letter, and two dashes for other names.
		usage := "--" + f.Name
		if len(f.Name) == 1 {
			usage = "-" + f.Name
		}
		// The value name is empty for a boolean flag.
		value, help := flag.UnquoteUsage(f)
		if value != "" {
			usage += " <" + value + ">"
		}
		spec.WriteString(indent + "flag " + strconv.Quote(usage) + " help=" + strconv.Quote(help))
		if value != "" && f.DefValue != "" {
			spec.WriteString(" default=" + strconv.Quote(f.DefValue))
		}
		spec.WriteString("\n")
	})
	for range words {
		indent = indent[4:]
		spec.WriteString(indent + "}\n")
	}
	if err := os.WriteFile(path, []byte(spec.String()), 0o644); err != nil {
		panic(err)
	}
	os.Exit(0)
}
GO
}

case $kind in
clap)
  file=$4 line=$5 command=$6 prepare=${7:-}
  code="if std::env::var_os(\"USAGE_SPEC\").is_some() { write_usage_spec($command); }"
  awk -v line="$line" -v code="$code" '
      !done && index($0, line) { print code; done = 1 }
      { print }
      END { exit !done }
    ' "$work/src/$file" >"$work/patched" || {
    echo "No line with \"$line\" in $file" >&2
    exit 1
  }
  mv "$work/patched" "$work/src/$file"
  # `clap_usage` does not write the environment variables of the
  # arguments. Thus, this function adds them to the spec.
  cat >>"$work/src/$file" <<RUST

#[allow(dead_code)]
fn write_usage_spec(mut command: clap::Command) -> ! {
    fn add_env(command: &clap::Command, spec: &mut clap_usage::usage::SpecCommand) {
        for arg in command.get_arguments() {
            let Some(env) = arg.get_env() else { continue };
            let env = Some(env.to_string_lossy().into_owned());
            if arg.is_positional() {
                let id = arg.get_id().as_str();
                if let Some(a) = spec.args.iter_mut().find(|a| a.name == id) {
                    a.env = env;
                }
            } else if let Some(f) = spec.flags.iter_mut().find(|f| {
                arg.get_long().is_some_and(|l| f.long.iter().any(|x| x == l))
                    || arg.get_short().is_some_and(|s| f.short.contains(&s))
            }) {
                f.env = env;
            }
        }
        for sub in command.get_subcommands() {
            if let Some(s) = spec.subcommands.get_mut(sub.get_name()) {
                add_env(sub, s);
            }
        }
    }
    let mut spec = clap_usage::spec(&mut command, "$program");
    command.build();
    add_env(&command, &mut spec.cmd);
    let path = std::env::var_os("USAGE_SPEC").expect("USAGE_SPEC");
    std::fs::write(path, format!("{spec}\\n")).expect("usage spec file");
    std::process::exit(0);
}
RUST
  # A build script that includes the changed file also needs the dependencies.
  build="cargo add clap_usage && cargo add clap --features env
if [ -e build.rs ]; then cargo add --build clap_usage && cargo add --build clap --features env; fi
cargo build --bin '$program' && USAGE_SPEC='$spec' \"\${CARGO_TARGET_DIR:-target}/debug/$program\""
  ;;
structopt)
  file=$4 line=$5 command=$6 prepare=${7:-}
  awk -v line="$line" -v code="write_usage_spec(&$command);" '
      !done && index($0, line) { print code; done = 1 }
      { print }
      END { exit !done }
    ' "$work/src/$file" >"$work/patched" || {
    echo "No line with \"$line\" in $file" >&2
    exit 1
  }
  mv "$work/patched" "$work/src/$file"
  # clap 2 has no integration of usage. Thus, this function writes the spec
  # from the fields of `App`.
  cat >>"$work/src/$file" <<RUST

/// Write the usage spec of \`app\` to the file \`\$USAGE_SPEC\` and stop the
/// program. If the variable is not set, do nothing.
fn write_usage_spec(app: &structopt::clap::App<'_, '_>) {
	use std::fmt::Write;
	use structopt::clap::{App, AppSettings, ArgSettings};

	fn text(out: &mut String, key: &str, value: Option<&str>) {
		if let Some(value) = value {
			write!(out, " {}={:?}", key, value.trim()).unwrap();
		}
	}

	fn walk(app: &App<'_, '_>, out: &mut String, indent: &str) {
		let p = &app.p;
		// The names of the flags, for \`requires\`.
		let mut names = std::collections::HashMap::new();
		for (name, short, long) in p.flags.iter().map(|f| (f.b.name, f.s.short, f.s.long))
			.chain(p.opts.iter().map(|o| (o.b.name, o.s.short, o.s.long)))
		{
			let flag = match (long, short) {
				(Some(long), _) => format!("--{}", long),
				(None, Some(short)) => format!("-{}", short),
				(None, None) => continue,
			};
			names.insert(name, flag);
		}
		let flags = p.flags.iter().map(|f| (&f.b, &f.s, None));
		let opts = p.opts.iter().map(|o| (&o.b, &o.s, Some(&o.v)));
		for (b, s, v) in flags.chain(opts) {
			let mut usage = Vec::new();
			if let Some(short) = s.short {
				usage.push(format!("-{}", short));
			}
			if let Some(long) = s.long {
				usage.push(format!("--{}", long));
			}
			if let Some(v) = v {
				let name = v.val_names.as_ref().and_then(|names| names.values().next().copied());
				usage.push(format!("<{}>", name.unwrap_or(b.name)));
			}
			write!(out, "{}flag {:?}", indent, usage.join(" ")).unwrap();
			text(out, "help", b.help);
			text(out, "long_help", b.long_help);
			if let Some(v) = v {
				if let Some((env, _)) = v.env {
					text(out, "env", Some(&env.to_string_lossy()));
				}
				if let Some(default) = v.default_val {
					text(out, "default", Some(&default.to_string_lossy()));
				}
			}
			if b.is_set(ArgSettings::Required) {
				out.push_str(" required=#true");
			}
			if b.is_set(ArgSettings::Multiple) {
				out.push_str(if v.is_some() { " var=#true" } else { " count=#true" });
			}
			if b.is_set(ArgSettings::Global) {
				out.push_str(" global=#true");
			}
			if b.is_set(ArgSettings::Hidden) {
				out.push_str(" hide=#true");
			}
			for (_, required) in b.requires.iter().flatten().filter(|(value, _)| value.is_none()) {
				text(out, "requires", names.get(required).map(String::as_str));
			}
			match v.and_then(|v| v.possible_vals.as_ref()) {
				Some(values) => writeln!(out, " {{\n{}    choices {}\n{}}}", indent,
					values.iter().map(|value| format!("{:?}", value)).collect::<Vec<_>>().join(" "), indent).unwrap(),
				None => out.push('\n'),
			}
		}
		for positional in p.positionals.values() {
			let (b, v) = (&positional.b, &positional.v);
			let usage = if b.is_set(ArgSettings::Required) {
				format!("<{}>", b.name)
			} else {
				format!("[{}]", b.name)
			};
			write!(out, "{}arg {:?}", indent, usage).unwrap();
			text(out, "help", b.help);
			text(out, "long_help", b.long_help);
			if let Some((env, _)) = v.env {
				text(out, "env", Some(&env.to_string_lossy()));
			}
			if let Some(default) = v.default_val {
				text(out, "default", Some(&default.to_string_lossy()));
			}
			if b.is_set(ArgSettings::Multiple) {
				out.push_str(" var=#true");
			}
			if b.is_set(ArgSettings::Hidden) {
				out.push_str(" hide=#true");
			}
			match v.possible_vals.as_ref() {
				Some(values) => writeln!(out, " {{\n{}    choices {}\n{}}}", indent,
					values.iter().map(|value| format!("{:?}", value)).collect::<Vec<_>>().join(" "), indent).unwrap(),
				None => out.push('\n'),
			}
		}
		for command in &p.subcommands {
			let meta = &command.p.meta;
			write!(out, "{}cmd {:?}", indent, meta.name).unwrap();
			text(out, "help", meta.about);
			text(out, "long_help", meta.long_about);
			if command.p.is_set(AppSettings::SubcommandRequired)
				|| command.p.is_set(AppSettings::SubcommandRequiredElseHelp)
			{
				out.push_str(" subcommand_required=#true");
			}
			if command.p.is_set(AppSettings::Hidden) {
				out.push_str(" hide=#true");
			}
			out.push_str(" {\n");
			let inner = format!("{}    ", indent);
			for (alias, _) in meta.aliases.iter().flatten() {
				writeln!(out, "{}alias {:?}", inner, alias).unwrap();
			}
			walk(command, out, &inner);
			writeln!(out, "{}}}", indent).unwrap();
		}
	}

	let path = match std::env::var_os("USAGE_SPEC") {
		Some(path) => path,
		None => return,
	};
	let mut out = String::new();
	writeln!(out, "bin {:?}", "$program").unwrap();
	if let Some(about) = app.p.meta.about {
		writeln!(out, "about {:?}", about.trim()).unwrap();
	}
	if app.p.is_set(AppSettings::SubcommandRequired)
		|| app.p.is_set(AppSettings::SubcommandRequiredElseHelp)
	{
		out.push_str("subcommand_required #true\n");
	}
	walk(app, &mut out, "");
	std::fs::write(path, out).expect("usage spec file");
	std::process::exit(0);
}
RUST
  build="cargo build --bin '$program' && USAGE_SPEC='$spec' \"\${CARGO_TARGET_DIR:-target}/debug/$program\""
  ;;
cobra)
  directory=$4 command=$5 prepare=${6:-}
  go_package=$(awk '/^package / { print $2; exit }' "$work/src/$directory"/*.go)
  # Go runs the `init` functions of a package in the order of the file
  # names. Thus, the other files add their commands before this file runs.
  cat >"$work/src/$directory/zz_usage_spec.go" <<GO
package $go_package

import (
	"os"

	cobra_usage "github.com/jdx/usage/integrations/cobra"
)

func init() {
	if path := os.Getenv("USAGE_SPEC"); path != "" {
		if err := cobra_usage.GenerateToFile($command, path); err != nil {
			panic(err)
		}
		os.Exit(0)
	}
}
GO
  build="export GOPROXY=https://proxy.golang.org GOFLAGS=-mod=mod && go get github.com/jdx/usage/integrations/cobra && go mod tidy && go build -o '$work/$program' . && USAGE_SPEC='$spec' '$work/$program'"
  ;;
flag)
  shift 3
  # The groups of 4 arguments. An odd argument at the end is <prepare>.
  groups=()
  while [ "$#" -ge 4 ]; do
    groups+=("$1" "$2" "$3" "$4")
    shift 4
  done
  prepare=${1:-}
  # The program builds in the directory of the first <file>.
  directory=$(dirname "${groups[0]}")
  runs=""
  root="'bin \"$program\"'"
  for ((i = 0; i < ${#groups[@]}; i += 4)); do
    file=${groups[i]} line=${groups[i + 1]} flagset=${groups[i + 2]} commands=${groups[i + 3]}
    awk -v line="$line" -v code="writeUsageSpec($flagset, \"$commands\")" '
        !done && index($0, line) { print code; done = 1 }
        { print }
        END { exit !done }
      ' "$work/src/$file" >"$work/patched" || {
      echo "No line with \"$line\" in $file" >&2
      exit 1
    }
    mv "$work/patched" "$work/src/$file"
    write_flag_spec "$(dirname "$file")" "$(awk '/^package / { print $2; exit }' "$work/src/$file")"
    runs+=" && USAGE_SPEC='$work/part$i.kdl' USAGE_SPEC_COMMANDS='$commands' '$work/$program' $commands"
    if [ -n "$commands" ] && $subcommand_required; then
      root="'bin \"$program\"' 'subcommand_required #true'"
    fi
  done
  # Use the Go modules of the package, because the build of the package
  # replaces the directory `vendor` of the source with them.
  if modules=$(nix build "$package.goModules" --no-link --print-out-paths 2>/dev/null); then
    mod_root=$(nix eval --raw "$package.modRoot")
    rm --recursive --force "$work/src/$mod_root/vendor"
    cp --recursive --no-preserve=mode "$modules" "$work/src/$mod_root/vendor"
  fi
  build="cd '$directory' && export GOPROXY=https://proxy.golang.org GOFLAGS=-mod=mod && go build -o '$work/$program' .$runs && { printf '%s\\n' $root; cat '$work'/part*.kdl; } >'$spec'"
  ;;
esac

if [ "$kind" = native ]; then
  nix shell "$package" --command "$program" "${@:4}" >"$spec"
else
  (cd "$work/src" && nix develop "$package" --command bash -euo pipefail -c "$prepare
$build")
fi

# The first line records the command and the version of the package.
# The `version` of the spec is the version that `--version` of the program
# shows. If the program does not set it, the spec gets the version of the
# package.
version=$(nix eval --raw "$package.version")
{
  # shellcheck disable=SC2016 # The backticks are text.
  printf '// Made by `%s` from %s %s.\n' "$command_line" "$name" "$version"
  grep --quiet '^version ' "$spec" || printf 'version "%s"\n' "$version"
  cat "$spec"
} >"$output/$program.usage.kdl"
usage lint "$output/$program.usage.kdl" >&2
echo "Wrote $output/$program.usage.kdl" >&2
