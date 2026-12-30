# frozen_string_literal: true

require_relative 'system_importer'

module RHDL
  module Examples
    module AO486
      module Import
        # The CPU and its two RAM models. The PC peripherals are supplied by
        # the host at run time, not by the MiSTer system.v project.
        class CpuImporter < SystemImporter
          DEFAULT_SOURCE_ROOT = File.join(DEFAULT_REFERENCE_ROOT, 'rtl')
          DEFAULT_SOURCE_PATH = File.join(DEFAULT_SOURCE_ROOT, 'ao486', 'ao486.v')
          DEFAULT_TOP = 'ao486'
          SYSTEM_MODELS = [].freeze

          def stage_verilog(workspace:)
            cpu_sources(source_path).stage(workspace)
          end
        end
      end
    end
  end
end
