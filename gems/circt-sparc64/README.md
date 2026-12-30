# circt-sparc64

The SPARC64 example translates the OpenSPARC dual-core Verilog into editable
Ruby. The companion [workspace guide](https://github.com/circtio/circt-workspace/tree/main/examples/sparc64)
describes the boot profile, Wishbone boundary and hardware model assumptions.

Set `CIRCT_EXAMPLES_ROOT` to the workspace’s `examples/` directory before
requiring the gem. You can load the checked-in classes without the RTL,
Slang or import reports.

```ruby
require 'circt/examples/sparc64'

sparc = CIRCT::Examples::SPARC64
top = sparc::Integration::ImportLoader.load_component_class
p top.verilog_module_name  # "s1_top"
```

To regenerate a tree, initialize the workspace reference submodule,
install the pinned CIRCT tools, GNU `patch` and `diff`, and set
`CIRCT_SLANG_PYTHON` to a Python interpreter with `pyslang==10.0.0`.

```ruby
result = sparc::Import::SystemImporter.new(
  top: 's1_top', output_dir: '/tmp/s1_top',
  patches_dir: sparc::Integration::ImportPatchSet::MINIMAL_PATCH_DIR
).run
raise result.diagnostics.join("\n") unless result.success?
p result.report_path
```

The default output is `examples/sparc64/import/TOP`. Choose a new or
empty directory or pass `clean_output: true` to replace a previous import
of the same top. In the workspace, the complete W1 system lives in
`examples/sparc64/raised/`. Its `s1_top/` subtree supplies both processors
and the bridge to each simulation profile. Review generated changes there
before replacing any edits.

The alternative `W1` profile adds the bus fabric, with external ports for
the board’s unavailable peripherals. The gem ships the importer and loader.
The workspace supplies the models, patches, raised Ruby and reference RTL.
