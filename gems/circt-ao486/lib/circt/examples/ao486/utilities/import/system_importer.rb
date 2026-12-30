# frozen_string_literal: true

require 'fileutils'
require 'json'
require 'tmpdir'
require 'circt/raise'
require_relative 'cpu_sources'

module RHDL
  module Examples
    module AO486
      module Import
        # MiSTer system.v is a separate mixed-language SoC. No inferred
        # blackboxes are allowed. Callers must supply explicit Verilog models
        # for the RAM and UART entities otherwise supplied by Quartus/VHDL.
        class SystemImporter
          DEFAULT_REFERENCE_ROOT = File.join(RHDL::Examples.root, 'ao486', 'reference')
          DEFAULT_COMMON_MEMORIES_ROOT = File.join(RHDL::Examples.root, 'common', 'memories')
          PATCHES_ROOT = File.join(RHDL::Examples.root, 'ao486', 'patches')
          DEFAULT_SOURCE_PATH = File.join(DEFAULT_REFERENCE_ROOT, 'rtl', 'system.v')
          DEFAULT_TOP = 'system'
          SYSTEM_MODELS = %w[dpram dpram_difclk gh_uart_16550].freeze

          Result = Struct.new(:output_dir, :workspace, :files_written, :diagnostics, :metadata, keyword_init: true) do
            def success?
              !files_written.empty?
            end
          end

          attr_reader :source_path, :output_dir, :top

          def initialize(output_dir:, source_path: self.class::DEFAULT_SOURCE_PATH, top: self.class::DEFAULT_TOP,
                         workspace_dir: nil, keep_workspace: false, models: {}, progress: nil)
            raise ArgumentError, 'output_dir is required' if output_dir.to_s.strip.empty?
            raise ArgumentError, "Expected top #{self.class::DEFAULT_TOP}" unless top.to_s == self.class::DEFAULT_TOP

            @source_path = File.expand_path(source_path)
            @output_dir = File.expand_path(output_dir)
            @top = top.to_s
            @workspace_dir = File.expand_path(workspace_dir) if workspace_dir
            @keep_workspace = keep_workspace || !@workspace_dir.nil?
            @models = models.transform_keys(&:to_s)
            unknown = @models.keys - self.class::SYSTEM_MODELS
            raise ArgumentError, "Unknown #{top} model bindings: #{unknown.join(', ')}" unless unknown.empty?

            @progress = progress
          end

          def run
            work = @workspace_dir || Dir.mktmpdir('ao486-source')
            result = Result.new(output_dir: output_dir, workspace: (@keep_workspace ? work : nil),
                                files_written: [], diagnostics: [], metadata: {})
            @progress&.call("Staging #{top} source files")
            staged = stage_verilog(workspace: work)
            report = ::CIRCT::Import.from_source(staged.fetch(:wrapper_path), frontend: :verilog, top: top,
                                                 include_dirs: staged.fetch(:staged_include_dirs), defines: {}, parameters: {},
                                                 source_root: work)
            unless report.success?
              result.diagnostics = report.diagnostics.map(&:message)
              return result
            end

            @progress&.call("Raising #{top} to Ruby")
            Dir.mktmpdir('ao486-ruby') do |dir|
              raised = ::CIRCT::Raise.to_dsl(report, out_dir: dir, strict: true)
              result.diagnostics = raised.diagnostics.map(&:message)
              next unless raised.success?
              verify_package!(report, staged, raised.files_written)

              result.metadata = portable_report(report.metadata, work).merge('ao486' => staged.fetch(:provenance))
              publish(result, raised.files_written)
            end
            result
          rescue SystemCallError, RuntimeError, ArgumentError, KeyError, JSON::ParserError, RHDL::Codegen::CIRCT::Source::Error => error
            result.diagnostics << error.message
            result
          ensure
            FileUtils.remove_entry(work) if work && !@keep_workspace && File.directory?(work)
          end

          def stage_verilog(workspace:)
            missing = SYSTEM_MODELS - @models.keys
            unless missing.empty?
              raise ArgumentError, "system.v needs explicit Verilog models for VHDL entities: #{missing.join(', ')}"
            end

            rtl = File.dirname(source_path)
            workspace = File.expand_path(workspace)
            cpu = cpu_sources(File.join(rtl, 'ao486/ao486.v')).stage(workspace)
            files = %w[cache/l2_cache.v common/simple_fifo.v common/cdc_vector_handshake_continuous.sv
                       common/synchronizer.sv soc/uart/uart.v soc/sound/opl3/opl3_pkg.sv]
            files.concat(Dir.glob(%w[soc/*.v soc/sound/*.{v,sv} soc/sound/opl3/*.{v,sv}], base: rtl).sort)
            inputs = files.uniq.to_h { |file| [file, File.join(rtl, file)] }
            inputs['system.v'] = source_path
            SYSTEM_MODELS.map { |key| @models.fetch(key) }.uniq.each_with_index do |source, index|
              inputs["models/device_#{index}.sv"] = source
            end
            wrapper = ProjectFiles.new(workspace).stage(inputs, wrapper: 'system_sources.sv',
                                                        header: '`include "ao486_sources.sv"')
            cpu[:provenance]['system_models'] = @models.transform_values { |path| Digest::SHA256.file(path).hexdigest }
            cpu[:provenance]['project'] = 'system_with_external_models'
            cpu.merge(wrapper_path: wrapper)
          end

          private

          def cpu_sources(path)
            CpuSources.new(source_path: path, memory_root: DEFAULT_COMMON_MEMORIES_ROOT, patches_root: PATCHES_ROOT)
          end

          def verify_package!(report, staged, files)
            modules = report.metadata.fetch('modules')
            definitions = modules.values.map { |entry| entry.fetch('definition') }
            missing = staged.fetch(:closure_modules) - definitions
            raise "Missing #{top} source definitions: #{missing.join(', ')}" unless missing.empty?
            raise "Missing #{top} in generated Ruby" unless modules.key?(top)

            expected = modules.keys.map { |name| "#{::CIRCT::Raise.underscore(name)}.rb" }
            generated = files.map { |path| File.basename(path) }
            return if expected.sort == generated.sort && generated.uniq.size == generated.size

            raise "Incomplete Ruby package for #{top}: expected #{expected.size} unique modules, got #{generated.uniq.size}"
          end

          def portable_report(value, work)
            case value
            when Hash then value.to_h { |key, item| [portable_report(key, work), portable_report(item, work)] }
            when Array then value.map { |item| portable_report(item, work) }
            when String then value.delete_prefix("#{work}/")
            else value
            end
          end

          def publish(result, files)
            project = ProjectFiles.new(output_dir)
            report = project.path('import_report.json')
            generated = files.map { |source| File.basename(source) }
            previous = File.file?(report) ? previous_generation(report) : []
            project.check!(generated, previous: previous)
            paths = files.map { |source| project.write(File.basename(source), File.binread(source)) }
            (previous - generated).each { |name| FileUtils.rm_f(project.path(name)) }
            project.write('import_report.json', JSON.pretty_generate(result.metadata) + "\n")
            result.files_written = paths
          end

          def previous_generation(report)
            metadata = JSON.parse(File.read(report))
            unless metadata.is_a?(Hash) && metadata['top'] == top && metadata['ao486'].is_a?(Hash) &&
                   metadata['modules'].is_a?(Hash) && metadata['modules'].key?(top)
              raise "Output directory contains a different project: #{output_dir}"
            end

            metadata.fetch('modules').keys.map do |name|
              file = "#{::CIRCT::Raise.underscore(name)}.rb"
              raise "Invalid generated filename: #{file}" unless File.basename(file) == file

              file
            end
          end
        end
      end
    end
  end
end
