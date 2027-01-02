# Ruby examples for CIRCT

The `circt-examples` gem installs seven boards and loads each one on first
use. Each board also has its own gem with the full Ruby implementation.
For the Rust graph interpreter, follow [Development](#development). It is
available from the source branch together with the matching
[Ruby SDK](https://github.com/circtio/circt-rb/tree/codex/portable-graph).

## Install from RubyGems

The following commands install the earlier prerelease with the Ruby interpreter.

Use Ruby 3.1 or newer. Install all seven boards and their Ruby dependencies
with one command. To build the SDK's `fiddle` dependency, you need a C
compiler, Make and the development headers for Ruby and libffi. For the
system Ruby on Debian or Ubuntu, install `build-essential`, `ruby-dev`
and `libffi-dev`.

```sh
gem install circt-examples -v 0.2.0.pre.1
```

For just the CPU below, run `gem install circt-cpu8 -v 0.2.0.pre.1`.
In a Bundler project, add `gem 'circt-examples', '0.2.0.pre.1'` or
`gem 'circt-cpu8', '0.2.0.pre.1'` to the Gemfile, run `bundle install`
and prefix Ruby commands with `bundle exec`.

## Try the educational CPU

Save this as `cpu.rb` and run `bundle exec ruby cpu.rb` in the source
checkout. The example needs no CIRCT tools or external ROM.

```ruby
require 'circt/examples/cpu8'

cpu = CIRCT::Examples::CPU8::Harness.new(memory_contents: [0xA0, 5, 0xF0])
cpu.step
puts cpu.acc # 5
puts cpu.cpu.backend # graph
```

For the umbrella gem, use `require 'circt/examples'` and the same constants.

| Gem | Require path | Example under `CIRCT::Examples` |
| --- | --- | --- |
| [circt-cpu8](gems/circt-cpu8) | `circt/examples/cpu8` | `CPU8::Harness` |
| [circt-mos6502](gems/circt-mos6502) | `circt/examples/mos6502` | `MOS6502::Assembler` |
| [circt-apple2](gems/circt-apple2) | `circt/examples/apple2` | `Apple2::Apple2` |
| [circt-gameboy](gems/circt-gameboy) | `circt/examples/gameboy` | `GameBoy::Gameboy` |
| [circt-riscv](gems/circt-riscv) | `circt/examples/riscv` | `RISCV::CPU`, `RISCV::Pipeline::CPU` |
| [circt-ao486](gems/circt-ao486) | `circt/examples/ao486` | `AO486::Import::CpuImporter` |
| [circt-sparc64](gems/circt-sparc64) | `circt/examples/sparc64` | `SPARC64::Import::SystemImporter` |

## What each gem needs

The five handwritten designs use `circt-components` and
`circt-graph-interpreter`. Hardware uses the Rust interpreter by default.
Ruby callbacks, including host-managed memory and I/O, run in Ruby.
Use `backend: :ruby` to check a component against the reference interpreter.
To compile a design, use a compiled
harness, or load a generated Game Boy tree, also install and require the
matching `circt` SDK. The [Game Boy importer](gems/circt-gameboy) has a
separate `circt/examples/gameboy/import` entry point. Compilation needs the
[pinned CIRCT tools](https://github.com/circtio/circt-rb#compile-and-simulate).
The AO486 and SPARC64 gems depend on the full SDK because they import RTL.

Supply ROMs, disk images, and reference RTL separately. The importer examples
use the workspace's [examples directory](https://github.com/circtio/circt-workspace/tree/main/examples)
for reference sources and optional patch profiles.
Set `CIRCT_EXAMPLES_ROOT` before requiring a gem to select a
different examples directory. You can also pass source paths directly, as
shown in the [AO486](gems/circt-ao486) and [SPARC64](gems/circt-sparc64)
examples. Generated designs and simulator build caches stay in the workspace.

## Try the packet router

The source checkout adds a [typed packet router](gems/circt-examples/lib/circt/examples/packet_router.rb).
After the development setup below, run the [scoreboard](test/packet_router.rb)
from this directory.

```sh
bundle exec ruby test/packet_router.rb
BACKENDS=graph,ruby,verilator bundle exec ruby test/packet_router.rb
```

The first command uses the Rust interpreter. The second also requires
the compiler and Verilator. Each input has a FIFO and each output has
a round-robin arbiter and a holding queue. A stalled consumer sees a
stable packet until it accepts the transfer. An out-of-range destination
raises `bad_route` and keeps the corresponding input's `ready` low.

The test drives three producers into two consumers, then two producers
into three consumers. It tracks every accepted packet by input and
destination, checks ordering, stalls consumers and drains the queues.

## Development

Use stable Rust and clone these projects into the same parent directory
with Git symlinks enabled. If you already have
[circt-workspace](https://github.com/circtio/circt-workspace) with its submodules,
start in `packages/circt-rb-examples` and skip the clone commands.

```sh
git clone -b codex/portable-graph https://github.com/circtio/circt-rb-examples.git
git clone -b codex/portable-graph https://github.com/circtio/circt-rb.git
git clone https://github.com/circtio/circt-host.git
git -C circt-host checkout --detach c4793902a63d5478c2d7b69f46540a48d01e4165
git clone https://github.com/circtio/circt-runtime.git
git -C circt-runtime checkout --detach c4432707d7ef24c53848f30c4fcb68b73bbecd24
cd circt-rb-examples
bundle install
cargo build --locked --release --lib --manifest-path ../circt-rb/gems/circt-graph-interpreter/ext/graph/Cargo.toml --target-dir ../circt-rb/pkg/graph
ruby ../circt-rb/test/packages.rb
```

To depend on just one board during development, use these paths in a
Gemfile beside the checked-out repositories.

```ruby
source 'https://rubygems.org'
gem 'circt-components', '= 0.2.0.pre.1', path: 'circt-rb/gems', glob: '*/*.gemspec'
gem 'circt-cpu8', '= 0.2.0.pre.1', path: 'circt-rb-examples/gems/circt-cpu8'
```

The standalone check above builds local gems in strict mode and runs
[the installed tests](test/installed.rb) with no compiler on `PATH`.
It checks the installed payload and declared dependencies, exercises each
simulation or importer, and checks the legacy and public namespaces.

With the pinned CIRCT tools and compiler package available, run
`bundle exec ruby test/compiled.rb` from this checkout. It builds the CPU8,
MOS 6502, Apple II, Game Boy and RISC-V hierarchies directly from their
Ruby generators. Recompiling each exported FIRRTL circuit must reproduce
the same verified MLIR bytecode.

In the full workspace, the existing `examples/*` commands, utilities,
and relative require paths use the same
Ruby files through compatibility links. The board gems contain the reusable
models and importers. CLI launchers, benchmarks, reference submodules and
test fixtures stay in the workspace. See the
[board guides](https://github.com/circtio/circt-docs/tree/main/docs)
for the runners and simulation commands.

Build an individual gem from its directory with RubyGems.

```sh
cd gems/circt-cpu8
gem build --strict --output /tmp/circt-cpu8.gem circt-cpu8.gemspec
```

If you already installed the SDK and all eight example gems into an isolated
`GEM_HOME` and `GEM_PATH`, run `ruby test/installed.rb` from this repository's
root outside Bundler.
