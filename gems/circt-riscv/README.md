# circt-riscv

RISC-V CPU models, peripherals and assembler.

```ruby
require 'circt/examples/riscv'

branch = CIRCT::Examples::RISCV::BranchCond.new('branch')
branch.set_input(:rs1_data, 1)
branch.set_input(:rs2_data, 2)
branch.set_input(:funct3, CIRCT::Examples::RISCV::Funct3::BLT)
branch.propagate
p branch.get_output(:branch_taken) # 1
```

Hardware uses the Rust graph interpreter from IRB or a script. Software
callbacks run in Ruby. For compilation or compiled simulation,
add the matching `circt` SDK and the pinned CIRCT tools. ROMs and other
software images are external inputs.
