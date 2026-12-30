# frozen_string_literal: true

require 'digest'
require 'open3'
require_relative 'project_files'

module RHDL
  module Examples
    module AO486
      module Import
        # The original MiSTer CPU project. Keep preprocessing and elaboration in
        # Slang. Only the two named RAM models and observer patch are local.
        class CpuSources
          MEMORY_MODELS = %w[altdpram.v altsyncram.v].freeze
          PATCHED_FILES = %w[cache/l1_icache.v ao486/ao486.v ao486/pipeline/pipeline.v ao486/pipeline/write.v].freeze
          SUPPORT = %w[cache/l1_icache.v common/simple_fifo_mlab.v common/simple_mult.v].freeze

          def initialize(source_path:, memory_root:, patches_root:)
            @source_path = File.expand_path(source_path)
            @root = File.expand_path('../..', @source_path)
            @memory_root = File.expand_path(memory_root)
            @patches = %w[observe.patch ram_defaults.patch].map { |file| File.expand_path(file, patches_root) }
          end

          def stage(workspace)
            root = File.expand_path(workspace)
            raise ArgumentError, 'The AO486 workspace must be outside the reference tree' if root == @root || root.start_with?("#{@root}/")
            originals = module_sources
            helpers = %w[ao486/defines.v ao486/startup_default.v] +
                      Dir.glob('ao486/autogen/*.v', base: @root).sort
            sources = originals.merge(helpers.to_h { |file| [file, File.join(@root, file)] })
            wrapper = ProjectFiles.new(root).stage(sources, wrapper: 'ao486_sources.sv',
                                                   header: '`timescale 1ns/1ps', include_files: originals.keys,
                                                   normalize: PATCHED_FILES)

            # The original cpu_export is an input-only synthesis translate_off
            # monitor. Expose the observed nets as pins without changing logic.
            # Explicitly bind omitted cache RAM pins to the model's documented
            # defaults. A floating active-high clock enable must not become zero.
            @patches.each do |patch|
              log, status = Open3.capture2e('patch', '--batch', '--fuzz=0', '--forward', '-p1', '-i', patch, chdir: root)
              raise "AO486 #{File.basename(patch)} failed: #{log}" unless status.success? && !log.include?('offset')
            end

            modules = originals.keys.to_h { |file| [File.basename(file, '.v'), file] }
            {
              wrapper_path: wrapper, staged_include_dirs: [root, File.join(root, 'ao486')],
              closure_modules: modules.keys, stub_modules: [],
              module_files_by_name: modules.transform_values { |file| originals.fetch(file) },
              staged_module_files_by_name: modules.transform_values { |file| File.join(root, file) },
              provenance: provenance(sources, root)
            }
          end

          private

          def module_sources
            # Read the simple path list without evaluating its Quartus Tcl.
            qip = File.join(@root, 'ao486', 'ao486.qip')
            paths = File.readlines(qip, chomp: true).filter_map do |line|
              next if line.strip.empty?

              file = line[%r{\Aset_global_assignment -name VERILOG_FILE \[file join \$::quartus\(qip_path\) ([a-z0-9_/]+\.v) \]\s*\z}, 1]
              raise "Unsupported AO486 project entry: #{line}" unless file
              next if file == 'defines.v'

              "ao486/#{file}"
            end
            sources = (paths + SUPPORT).to_h { |file| [file, File.join(@root, file)] }
            sources['ao486/ao486.v'] = @source_path
            MEMORY_MODELS.each { |file| sources["models/#{file}"] = File.join(@memory_root, file) }
            sources
          end

          # Each pair is [first staged line, first original line] in a run.
          # Added lines map to nil and are attributed to the matching patch.
          def line_maps
            maps = {}
            @patches.each do |path|
              current = nil
              original = staged = nil
              File.foreach(path) do |line|
                case line
                when %r{\A\+\+\+ b/(.+)$}
                  current = maps[Regexp.last_match(1)] = { 1 => 1 }
                when /\A@@ -(\d+)(?:,\d+)? \+(\d+)/
                  original = Regexp.last_match(1).to_i
                  staged = Regexp.last_match(2).to_i
                when /\A-/ then original += 1 if original && !line.start_with?('--- ')
                when /\A\+/
                  current[staged] = nil
                  staged += 1
                  current[staged] = original
                when /\A /
                  current[staged] = original
                  staged += 1
                  original += 1
                end
              end
            end
            maps.transform_values do |map|
              map.each_with_object([]) do |(line, original), ranges|
                start, source = ranges.last
                next if start && original == (source && source + line - start)

                ranges << [line, original]
              end
            end
          end

          def provenance(sources, root)
            maps = line_maps
            {
              'patches' => @patches.to_h { |path| [File.basename(path), Digest::SHA256.file(path).hexdigest] },
              'excluded_monitors' => ['pipeline.cpu_export_inst'],
              'memory_models' => MEMORY_MODELS,
              'files' => sources.to_h do |file, source|
                [file, { 'source_sha256' => Digest::SHA256.file(source).hexdigest,
                         'staged_sha256' => Digest::SHA256.file(File.join(root, file)).hexdigest,
                         'line_map' => maps.fetch(file, [[1, 1]]) }]
              end
            }
          end
        end
      end
    end
  end
end
