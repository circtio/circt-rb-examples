# frozen_string_literal: true

require 'circt/components'

module CIRCT::Examples
  # One input FIFO per producer and a round-robin arbiter per destination.
  # The output holding queues make each grant irrevocable once presented.
  # An invalid destination is reported on bad_route and is never accepted.
  class PacketRouter < CIRCT::Component
    clocked!
    parameter :inputs, default: 3
    parameter :outputs, default: 2
    parameter :depth, default: 2
    parameter :width, default: 16
    parameter :sync, default: false

    behavior do
      n, m, w = param(:inputs), param(:outputs), param(:width)
      raise CIRCT::Typed::Error, 'Router dimensions must be positive' unless [n, m, w, depth].all?(&:positive?)

      packet = bundle(dst: uint(log2_up(m)), data: uint(w))
      result = bundle(src: uint(log2_up(n)), data: uint(w))
      incoming = io(:ingress, flipped(vec(n, decoupled(packet))))
      outgoing = io(:egress, vec(m, irrevocable(result)))
      errors = output(:bad_route, vec(n, bool))

      fifos = n.times.map do |i|
        fifo = instance(:"input_#{i}", CIRCT::IP::Queue, entries: depth, type: packet, sync: sync)
        port = incoming[i]
        legal = port.bits.dst < m
        errors[i] <= port.valid & !legal
        fifo.enq.bits <= port.bits
        fifo.enq.valid <= port.valid & legal
        port.ready <= fifo.enq.ready & legal
        fifo
      end

      arbiters = m.times.map do |j|
        arb = instance(:"select_#{j}", CIRCT::IP::RRArbiter, ports: n, type: result)
        fifos.each_with_index do |fifo, i|
          head = fifo.deq
          req = arb.requests[i]
          req.valid <= head.valid & (head.bits.dst == j)
          req.bits.data <= head.bits.data
          req.bits.src <= i
        end
        slot = instance(:"output_#{j}", CIRCT::IP::Queue, entries: 1, type: result, pipe: true)
        slot.enq <= arb.out
        outgoing[j] <= slot.deq
        arb
      end
      fifos.each_with_index do |fifo, i|
        fifo.deq.ready <= arbiters.each_with_index.map do |arb, j|
          (fifo.deq.bits.dst == j) & arb.requests[i].ready
        end.reduce(:|)
      end
    end
  end
end
