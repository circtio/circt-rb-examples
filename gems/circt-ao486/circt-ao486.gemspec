# frozen_string_literal: true

require_relative '../../gem_spec'

CirctExamplesGem.build(
  __FILE__,
  summary: 'Editable Ruby import and RTL parity programs for the MiSTer ao486 CPU',
  dependencies: %w[circt]
)
