# frozen_string_literal: true

require 'circt' if ENV['BACKENDS']
require 'circt/examples/packet_router'

# One scoreboard per input detects reordering across a blocked queue.
# Independent token IDs also detect drops, duplicates and misrouting.
def check_router(dut, inputs, outputs)
  dut.reset
  random = Random.new(2026)
  blocked = Array.new(outputs)
  outstanding = Hash.new { |h, k| h[k] = [] }
  accepted = 0
  delivered = 0
  pending = Array.new(inputs)
  280.times do |cycle|
    inputs.times do |i|
      if cycle < 220 && random.rand(4) > 0
        pending[i] ||= {dst: cycle < 50 ? 0 : random.rand(outputs), data: cycle * inputs + i}
      end
      dut.poke([:ingress, i], valid: !pending[i].nil?, bits: pending[i] || {dst: 0, data: 0})
    end
    ready = Array.new(outputs) { cycle >= 220 || (cycle % 11 < 8 && random.rand(4) > 0) }
    ready.each_with_index { |v, j| dut.poke([:egress, j, :ready], v) }
    dut.evaluate
    inputs.times do |i|
      next unless pending[i] && dut.peek([:ingress, i, :ready]) == 1
      pkt = pending[i]
      outstanding[[i, pkt[:dst]]] << pkt[:data]
      pending[i] = nil
      accepted += 1
    end
    outputs.times do |j|
      if blocked[j]
        dut.expect([:egress, j, :valid], true)
        dut.expect([:egress, j, :bits], blocked[j])
      end
      next if dut.peek([:egress, j, :valid]).zero?
      pkt = dut.peek([:egress, j, :bits])
      blocked[j] = ready[j] ? nil : pkt
      next unless ready[j]
      expected = outstanding[[pkt.fetch(:src), j]].shift
      raise "cycle #{cycle}, output #{j}, received #{pkt}, expected #{expected}" unless pkt.fetch(:data) == expected
      delivered += 1
    end
    dut.step
  end
  raise "accepted #{accepted}, delivered #{delivered}" unless accepted == delivered && delivered > 95 && outstanding.values.all?(&:empty?)
  if outputs == 3
    dut.poke([:ingress, 0], valid: true, bits: {dst: 3, data: 22}).evaluate
    dut.expect([:bad_route, 0], true).expect([:ingress, 0, :ready], false)
  end
  puts "#{dut.backend} #{inputs}x#{outputs}: #{accepted} packets delivered in order, no loss or duplication."
end

[[3, 2, 3], [2, 3, 1]].each do |inputs, outputs, depth|
  generator = CIRCT::Examples::PacketRouter
  args = {inputs: inputs, outputs: outputs, depth: depth, width: 12}
  if ENV['BACKENDS']
    ENV['BACKENDS'].split(',').each do |backend|
      CIRCT::Test.simulate_raw(generator, backend: backend.to_sym, parameters: args) { |dut| check_router(dut, inputs, outputs) }
    end
  else
    check_router(generator.new(**args), inputs, outputs)
  end
end
