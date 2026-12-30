# frozen_string_literal: true

require 'digest/sha2'
require 'fileutils'
require 'json'
require 'open3'
require_relative 'source_profile'

module RHDL
  module Examples
    module SPARC64
      module Import
        # One translation unit for Slang, Moore and independent Verilator.
        # Keep the original TLB, LSU, register file and priority loops intact.
        class SourceBundle
          ROOT = File.join(RHDL::Examples.root, 'sparc64')
          MODELS = %w[pcx_fifo cachedir st2].to_h { |name| [name, File.join(ROOT, 'models', "#{name}.v")] }.freeze
          FORWARDING = File.join(ROOT, 'patches', 'source', 'dfq_forwarding.patch')
          DFQ = 'T1-common/srams/bw_r_rf32x152b.v'
          DFQ_BEFORE = '773a14ab13f6b1b090d4908bad965dad6d4c08cabc0b1fe4b3d398b4490fe109'
          DFQ_AFTER = 'bc3e606618ac66b1bf4f80a74786ac2b848ed100081e38d735c4315246d4d1f8'
          DEFINES = { 'FPGA_SYN' => '1', 'NO_SCAN' => '1', 'CMP_CLK_PERIOD' => '1333' }.freeze
          INPUTS = [__FILE__, File.join(__dir__, 'source_profile.rb'), FORWARDING, *MODELS.values].freeze
          BOARD_IP = %w[dram_wb WBFLASH eth_sgmii uart_top pll ST VIO].freeze

          def initialize(reference_root:, active_root:, patches:, reference: false)
            @original = reference_root
            @active = active_root
            @patches = patches
            @reference = reference
          end

          def stage(workspace, resolved, headers)
            top = resolved.dig(:top, :name)
            raise ArgumentError, "Unsupported SPARC64 source top #{top.inspect}" unless %w[s1_top W1].include?(top)

            root = File.expand_path('source_rtl', workspace)
            profile = SourceProfile.new unless @reference
            modules = resolved.fetch(:module_files).map { |path| relative(path) }
            files = modules | headers.map { |path| relative(path) }
            files.each do |file|
              target = File.join(root, file)
              FileUtils.mkdir_p(File.dirname(target))
              syntax = self.class.prepare(file, File.binread(File.join(@active, file)))
              File.binwrite(target, profile ? profile.prepare(file, syntax) : syntax)
            end
            # The independent RTL run retains the original blocking assignment.
            # Only the importer receives an explicit same-address bypass.
            dfq = files.include?(DFQ) && !@reference
            apply_forwarding(root) if dfq
            FileUtils.mkdir_p(File.join(root, 'models'))
            models = MODELS.transform_values do |path|
              target = File.join(root, 'models', File.basename(path))
              FileUtils.cp(path, target)
              target
            end
            wrapper = File.join(root, "#{top}.sv")
            File.open(wrapper, 'w') do |io|
              io.puts '`timescale 1ns/1ps', '`begin_keywords "1364-2005"'
              modules.each { |file| io.puts %(`include "#{file}") }
              io.puts '`end_keywords'
              models.each_key { |name| io.puts %(`include "models/#{name}.v") }
            end

            includes = [root] + resolved.fetch(:include_dirs).map { |dir| File.join(root, relative(dir)) }
            includes.each { |directory| FileUtils.mkdir_p(directory) }
            index = resolved.fetch(:module_files_by_name).transform_values { |path| File.join(root, relative(path)) }
            metadata = {
              'profile' => top == 'W1' ? 'W1_wishbone' : 's1_top', 'top' => top,
              'external_peripherals' => top == 'W1' ? BOARD_IP : [],
              'dfq_scheduling' => dfq ? 'explicit_forwarding' : 'original',
              'bindings' => profile ? SourceProfile::BINDINGS.select { |pin, _| index.key?(pin.partition('.').first) } : {},
              'unused_test_outputs' => profile && files.include?('os2wb/s1_top.v') ? SourceProfile::UNUSED_OUTPUTS : [],
              'two_state_tie_offs' => profile ? profile.tie_offs : [],
              'defines' => DEFINES, 'translation_unit' => File.basename(wrapper),
              'translation_sha256' => Digest::SHA256.file(wrapper).hexdigest,
              'include_dirs' => ['.'] + resolved.fetch(:include_dirs).map { |dir| relative(dir) },
              'module_files' => modules, 'modules' => resolved.fetch(:module_files_by_name).transform_values { |path| relative(path) },
              'patches' => (@patches + (dfq ? [FORWARDING] : [])).to_h do |path|
                [File.basename(path), Digest::SHA256.file(path).hexdigest]
              end,
              'models' => models.transform_values { |path| Digest::SHA256.file(path).hexdigest },
              'files' => files.to_h { |file| [file, provenance(file, root)] }
            }
            metadata['event_controls'] = profile.event_controls if profile && !profile.event_controls.empty?
            metadata['cycle_delays'] = profile.cycle_delays if profile && !profile.cycle_delays.empty?
            manifest = File.join(root, 'source_manifest.json')
            File.write(manifest, JSON.pretty_generate(metadata))
            {
              input_path: wrapper, staged_root: root, staged_top_file: wrapper,
              include_dirs: resolved.fetch(:include_dirs), staged_include_dirs: includes, defines: DEFINES,
              source_files: files.map { |file| File.join(root, file) } + models.values,
              staged_source_paths_by_module: index.merge(models),
              tool_args: includes.map { |dir| "-I#{dir}" } + DEFINES.map { |key, value| "-D#{key}=#{value}" },
              bindings: metadata.fetch('bindings'), provenance: metadata, manifest_path: manifest
            }
          end

          private

          def relative(path)
            prefix = "#{@active}/"
            raise ArgumentError, "Source outside SPARC64 tree: #{path}" unless path.start_with?(prefix)

            path.delete_prefix(prefix)
          end

          def self.prepare(file, source)
            text = source.gsub("\r\n", "\n")
            # Verilog-1995 instance parameters may omit the parentheses.
            text.gsub!(/\b([A-Za-z_][A-Za-z0-9_$]*)[ \t]+#[ \t]*(\d+)[ \t]+([A-Za-z_][A-Za-z0-9_$]*)[ \t]*\(/,
                       '\1 #(\2) \3(')
            # Exclude explicit synthesis-only pragmas' simulation monitors
            # without shifting the source locations of surrounding logic.
            text.gsub!(%r{//\s*synopsys translate_off.*?//\s*synopsys translate_on}m) { |s| "\n" * s.count("\n") }
            case file
            when 'os2wb/os2wb_dual.v'
              %w[fifo_rd fifo_rd1 cpu cpu2].each do |name|
                raise ArgumentError, "Missing bridge register #{name}" unless text.sub!(/^reg #{name};$/, '')
              end
              text.sub!(/^pcx_fifo pcx_fifo_inst\(/, "reg fifo_rd, fifo_rd1, cpu, cpu2;\npcx_fifo pcx_fifo_inst(")
              text.sub!(/\.ready\(ready\),(\s*\/\/ Directory init done)/, '.ready(ready)\1')
            when 'T1-CPU/spu/spu_mactl.v'
              # This output is already declared and referenced before its net initializer.
              text.sub!(/^wire spu_lsu_unc_error_w =/, 'assign spu_lsu_unc_error_w =')
            when 'Top/W1.v'
              return board_wrapper(text)
            end
            text
          end

          # Expose the peripheral-facing Wishbone endpoints instead of replacing
          # off-chip devices and missing FPGA IP with undriven module stubs.
          def self.board_wrapper(text)
            notice = text[/\A.*?^module W1\(/m]
            master = text[/^wire \[63:0\] m0_dat_i;.*?^wire +m0_ack_o;/m]
            fabric = text[/^wb_conbus_top wishbone \(.*?^s1_top cpu \(.*?^[ \t]*\);/m]
            raise ArgumentError, 'Unknown W1 CPU or interconnect layout' unless notice && master && fabric

            pins = ['input wb_clk_i', 'input wb_rst_i', 'input eth_irq']
            %w[m1 s0 s1 s2 s3 s4].each do |endpoint|
              control = endpoint == 'm1' ? 'i' : 'o'
              response = endpoint == 'm1' ? 'o' : 'i'
              signals = %W[dat_i dat_o adr_#{control} sel_#{control} we_#{control} cyc_#{control} stb_#{control} ack_#{response}]
              signals += %W[err_#{response} rty_#{response} cab_#{control}] unless endpoint == 's0'
              signals.each do |signal|
                direction = signal.end_with?('_i') ? 'input' : 'output'
                width = case signal
                        when /\A(dat|adr)_/ then '[63:0] '
                        when /\Asel_/ then '[7:0] '
                        end
                pins << "#{direction} #{width}#{endpoint}_#{signal}"
              end
            end
            "#{notice}\n  #{pins.join(",\n  ")}\n);\n#{master}\n#{fabric}\nendmodule\n"
          end

          private_class_method :board_wrapper

          def apply_forwarding(root)
            file = File.join(root, DFQ)
            raise ArgumentError, 'Unreviewed fill queue memory model' unless Digest::SHA256.file(file).hexdigest == DFQ_BEFORE

            log, result = Open3.capture2e('patch', '--batch', '--forward', '--fuzz=0', '-p1', '-i', FORWARDING, chdir: root)
            unless result.success? && Digest::SHA256.file(file).hexdigest == DFQ_AFTER
              raise ArgumentError, "SPARC64 fill queue memory patch failed: #{log}"
            end
          end

          # Map unchanged runs to their original line numbers. Changed lines
          # have no exact source correspondence and carry a nil origin.
          def provenance(file, root)
            source = File.join(@original, file)
            staged = File.join(root, file)
            before = Digest::SHA256.file(source).hexdigest
            after = Digest::SHA256.file(staged).hexdigest
            ranges = [[1, 1]]
            if before != after
              diff, status = Open3.capture2e('diff', '-U0', '--strip-trailing-cr', source, staged)
              raise ArgumentError, "Cannot map staged source #{file}" unless [0, 1].include?(status.exitstatus)

              diff.scan(/^@@ -(\d+)(?:,(\d+))? \+(\d+)(?:,(\d+))? @@/) do |old, removed, line, added|
                count = (added || 1).to_i
                start = line.to_i + (count.zero? ? 1 : 0)
                ranges.pop if ranges.last&.first == start
                ranges << [start, nil] if count.positive?
                ranges << [start + count, old.to_i + [(removed || 1).to_i, 1].max]
              end
            end
            { 'source_sha256' => before, 'staged_sha256' => after, 'line_map' => ranges }
          end
        end
      end
    end
  end
end
