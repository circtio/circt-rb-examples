# frozen_string_literal: true

# Exercise the board gems in their own bundle, without the integration
# workspace's library aliases or its reference RTL and build artifacts.
require 'circt'
require 'circt/examples'

[
  CIRCT::Examples::CPU8::CPU,
  CIRCT::Examples::MOS6502::CPU,
  CIRCT::Examples::Apple2::Apple2,
  CIRCT::Examples::GameBoy::Gameboy,
  CIRCT::Examples::RISCV::CPU
].each do |board|
  compiled = CIRCT.compile(board, frontend: :ruby, fresh: true)
  raise "#{board} skipped FIRRTL" unless compiled.provenance.fetch('lowering') == 'firrtl'
  raise "#{board} lost its children" unless compiled.hierarchy.size > 1

  replay = CIRCT.compile(compiled.firrtl, frontend: :firrtl)
  raise "#{board} replay changed the top" unless replay.top_name == compiled.top_name
  raise "#{board} replay changed the verified hardware" unless replay.bytecode == compiled.bytecode

  puts "Verified #{compiled.top_name} and #{compiled.hierarchy.size - 1} child definitions"
end
