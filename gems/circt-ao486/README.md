# circt-ao486

Import the MiSTer ao486 CPU into editable Ruby. The gem supplies the project
description and parity programs. The [CIRCT workspace](https://github.com/circtio/circt-workspace)
contains the checked-in CPU, board runners, observer patches and RAM models.

## Run the checked-in CPU

From the workspace root, install the workspace dependencies and pinned CIRCT
tools, then run the BIOS with the default native simulator.

```sh
bundle exec circt examples ao486 --bios --headless --cycles 1500
```

All three native backends read `examples/ao486/raised`, elaborate Ruby and lower
through FIRRTL. Pass `--mode verilog` for Verilator or `--mode circt` for Arcilator.
Running the saved design needs neither the upstream RTL checkout nor Python.
Set `AO486_RUBY_DIR` to run an alternate generated package.

## Regenerate from the original RTL

The CPU project uses the pinned
[MiSTer ao486](https://github.com/MiSTer-devel/ao486_MiSTer) reference submodule.
The import uses CIRCT Moore and `pyslang==10.0.0`. Point
`CIRCT_SLANG_PYTHON` at a Python interpreter with that package installed.
It defaults to `python3`.

```sh
git submodule update --init examples/ao486/reference
python3 -m venv .venv
.venv/bin/python -m pip install pyslang==10.0.0
export CIRCT_SLANG_PYTHON="$PWD/.venv/bin/python"
bundle exec circt examples ao486 import --out tmp/ao486
diff -ru examples/ao486/raised tmp/ao486
```

The output contains Ruby components and `import_report.json`. The report
identifies fixed and reusable configurations, startup unknowns, source locations,
file hashes and the mapping from staged lines to original source lines. Write
to a separate directory when reviewing changes to avoid replacing local edits.

When using the gem directly, set `CIRCT_EXAMPLES_ROOT` to the workspace's
`examples` directory before requiring it.

```ruby
require 'circt/examples/ao486'

project = CIRCT::Examples::AO486::Import::CpuImporter.new(output_dir: 'tmp/ao486')
result = project.run
raise result.diagnostics.join("\n") unless result.success?
puts result.files_written
```

`project.stage_verilog(workspace: 'tmp/ao486-rtl')` prepares the reference
sources without compiling. Staging uses the system `patch` command.
`bundle exec circt examples ao486 parity` runs the original RTL in Verilator
and compares both clock phases against the Ruby CPU. The parity programs
require LLVM's assembler and object-copy tools.

## Board boundary

The workspace PC supplies peripherals on the host. MiSTer's `system.v` is a
separate mixed-language board project. Importing it with `--top system`
requires explicit Verilog model bindings for `dpram`, `dpram_difclk` and
`gh_uart_16550` using repeated `--model NAME=FILE` options. Missing models
or unsupported source constructs stop the import. The CPU checks cover the
host-backed PC and do not establish parity for that board.

The pinned board's `soc/dma.v` also uses names before their declarations.
The strict Moore frontend rejects that source even with all three bindings.
The supported target for this release is the `ao486` CPU.
