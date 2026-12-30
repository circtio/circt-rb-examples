# frozen_string_literal: true

require 'fileutils'
require 'open3'
require 'shellwords'
require 'tmpdir'
require 'json'
require 'set'
require 'rhdl/examples'
require_relative 'source_bundle'

module RHDL
  module Examples
    module SPARC64
      module Import
        class SystemImporter
          DEFAULT_REFERENCE_ROOT = File.join(RHDL::Examples.root, 'sparc64', 'reference')
          DEFAULT_TOP = 's1_top'
          DEFAULT_TOP_FILE = File.join(DEFAULT_REFERENCE_ROOT, 'os2wb', 's1_top.v')
          RAISED_ROOT = File.join(RHDL::Examples.root, 'sparc64', 'raised')
          IMPORT_ROOT = File.join(RHDL::Examples.root, 'sparc64', 'import')
          DEFAULT_OUTPUT_DIR = File.join(IMPORT_ROOT, DEFAULT_TOP)
          # Date of the board translation revision. Regeneration on another
          # day must reproduce the same source files for both profiles.
          MODIFICATION_NOTICE = '# Modified 2026-12-30 by circtio. Translated from W1 RTL for two-state simulation.'
          DEFAULT_HEADER_SEARCH_DIRS = [
            File.join(DEFAULT_REFERENCE_ROOT, 'T1-common', 'include')
          ].freeze
          EXCLUDED_SOURCE_PATHS = [
            File.join(DEFAULT_REFERENCE_ROOT, 'T1-common', 'srams', 'bw_r_tlb.v')
          ].freeze
          BOARD_PERIPHERAL_PREFIXES = [
            File.join(DEFAULT_REFERENCE_ROOT, 'WB2ALTDDR3'),
            File.join(DEFAULT_REFERENCE_ROOT, 'NOR-flash'),
            File.join(DEFAULT_REFERENCE_ROOT, 'OC-UART'),
            File.join(DEFAULT_REFERENCE_ROOT, 'OC-Ethernet')
          ].freeze
          INSTANCE_KEYWORDS = %w[
            module if else for case while begin end always always_ff always_comb
            assign wire reg logic input output inout localparam parameter generate
            endgenerate function endfunction task endtask initial package import
            typedef enum struct
          ].freeze
          Result = Struct.new(
            :success,
            :output_dir,
            :workspace,
            :staged_root,
            :staged_top_file,
            :include_dirs,
            :staged_include_dirs,
            :files_written,
            :manifest_path,
            :report_path,
            :diagnostics,
            :raise_diagnostics,
            :closure_modules,
            :module_files_by_name,
            :module_source_relpaths,
            :staged_source_paths_by_module,
            keyword_init: true
          ) do
            def success?
              !!success
            end
          end

          attr_reader :reference_root, :top, :top_file, :output_dir, :workspace_dir, :keep_workspace,
                      :clean_output, :maintain_directory_structure, :strict, :progress_callback,
                      :patches_dir

          def initialize(reference_root: DEFAULT_REFERENCE_ROOT,
                         top: DEFAULT_TOP,
                         top_file: nil,
                         output_dir: nil,
                         workspace_dir: nil,
                         keep_workspace: false,
                         clean_output: false,
                         maintain_directory_structure: true,
                         strict: true,
                         progress: nil,
                         patches_dir: nil)
            @reference_root = File.expand_path(reference_root)
            @top = top.to_s
            raise ArgumentError, "Unsupported SPARC64 top #{@top.inspect}" unless %w[W1 s1_top].include?(@top)

            default_file = @top == 's1_top' ? 'os2wb/s1_top.v' : 'Top/W1.v'
            @top_file = File.expand_path(top_file || File.join(@reference_root, default_file))
            @output_dir = File.expand_path(output_dir || File.join(IMPORT_ROOT, @top))
            @workspace_dir = workspace_dir && File.expand_path(workspace_dir)
            @keep_workspace = keep_workspace
            @clean_output = clean_output
            @maintain_directory_structure = maintain_directory_structure
            @strict = strict
            @progress_callback = progress
            @patches_dir = normalize_patches_dir(patches_dir)
            @resolved_include_cache = {}
            @prepared_reference_root = nil
            @prepared_top_file = nil
          end

          def run
            require 'circt/raise'

            previous_output_entries!
            if workspace_dir && Dir.exist?(workspace_dir) && !Dir.empty?(workspace_dir)
              raise ArgumentError, 'SPARC64 workspace must be a new or empty directory'
            end

            workspace = workspace_dir || Dir.mktmpdir('circt_sparc64_import')
            emit_progress("resolve #{top} and stage Verilog")
            resolved = resolve_sources(workspace: workspace)
            bundle = write_import_source_bundle(workspace: workspace, resolved: resolved)
            result = Result.new(
              success: false, workspace: workspace, output_dir: output_dir, files_written: [],
              diagnostics: [], raise_diagnostics: [], staged_root: bundle.fetch(:staged_root),
              staged_top_file: bundle.fetch(:staged_top_file), include_dirs: resolved.fetch(:include_dirs),
              staged_include_dirs: bundle.fetch(:staged_include_dirs), closure_modules: resolved.fetch(:closure_modules),
              module_files_by_name: resolved.fetch(:module_files_by_name),
              module_source_relpaths: resolved.fetch(:module_source_relpaths),
              staged_source_paths_by_module: bundle.fetch(:staged_source_paths_by_module)
            )

            emit_progress('read Slang and CIRCT Moore source information')
            report = ::CIRCT::Import.from_source(
              bundle.fetch(:input_path), frontend: :verilog, top: top,
              include_dirs: bundle.fetch(:staged_include_dirs), defines: bundle.fetch(:defines),
              bindings: bundle.fetch(:bindings), source_root: bundle.fetch(:staged_root)
            )
            result.diagnostics = report.diagnostics.map(&:message)
            return result unless report.success?

            emit_progress("raise editable Ruby for #{top}")
            Dir.mktmpdir('raise', workspace) do |scratch|
              raised = ::CIRCT::Raise.to_dsl(report, out_dir: scratch, strict: strict)
              result.raise_diagnostics = raised.diagnostics
              return result unless raised.success?

              publish_source!(result, report, raised, bundle)
            end
            result
          rescue StandardError, SystemStackError => e
            result ||= Result.new(success: false, output_dir: output_dir, workspace: workspace_dir, files_written: [],
                                  diagnostics: [], raise_diagnostics: [])
            result.diagnostics << e.message
            result
          ensure
            FileUtils.rm_rf(workspace) if workspace && !workspace_dir && !keep_workspace
          end

          def resolve_sources(workspace: nil)
            validate_workspace!(workspace) if workspace
            prepare_import_source_tree!(workspace) if patches_dir
            validate_source_inputs!

            all_module_files = candidate_verilog_files.select { |path| module_defining_verilog_file?(path) }
            duplicate_modules = duplicate_module_definitions(all_module_files)
            unless duplicate_modules.empty?
              details = duplicate_modules.sort.map { |name, paths| "#{name}=#{paths.map { |p| source_relative_path(p) }.join(',')}" }
              raise ArgumentError, "Duplicate SPARC64 module definitions: #{details.join(' | ')}"
            end

            module_paths = module_index(all_module_files)
            raise ArgumentError, "Top module '#{top}' not found under #{reference_root}" unless module_paths.key?(top)

            graph = module_reference_graph(all_module_files)
            module_files = ordered_module_paths(top, graph, module_paths)
            top_path = File.expand_path(active_top_file)
            if top == 'W1'
              module_files.reject! do |path|
                File.expand_path(path) != top_path && board_peripheral_source?(path)
              end
            end
            module_files << top_path if File.file?(top_path)
            module_files.uniq!
            active_module_files_by_name = module_index(module_files)
            layout_module_paths = full_reference_module_index_for_layout.merge(module_paths)

            {
              top: {
                name: top,
                file: top_path,
                language: 'verilog'
              },
              files: module_files.map { |path| { path: path, language: 'verilog', library: nil } },
              module_files: module_files,
              closure_modules: active_module_files_by_name.keys.sort,
              module_files_by_name: active_module_files_by_name,
              module_source_relpaths: layout_module_paths.transform_values { |path| source_relative_path(path) },
              include_dirs: include_dirs_for_files(module_files)
            }
          end

          def write_import_source_bundle(workspace:, resolved: nil, reference: false)
            validate_workspace!(workspace) if resolved
            require_new_stage!(File.expand_path('source_rtl', workspace))
            resolved ||= resolve_sources(workspace: workspace)
            bundle = SourceBundle.new(reference_root: reference_root, active_root: active_reference_root,
                                      patches: patches_dir ? patch_series_files(patches_dir) : [],
                                      reference: reference)
            bundle.stage(workspace, resolved, header_dependency_paths(resolved.fetch(:module_files)))
          end

          private

          # Both profiles use the same generated CPU. Place that complete
          # subtree at s1_top/ when exporting the larger Wishbone system.
          # Follow the elaborated instance graph, including specializations.
          def nested_cpu(modules)
            shared = Set.new
            return shared unless top == 'W1' && maintain_directory_structure && modules.key?('s1_top')

            pending = ['s1_top']
            until pending.empty?
              name = pending.pop
              next unless shared.add?(name)

              pending.concat(modules.fetch(name).fetch('instances').values)
            end
            shared
          end

          # Only publish after every source has been raised. The original RTL,
          # Moore assembly and scratch paths do not belong to the runtime tree.
          def publish_source!(result, report, raised, bundle)
            modules = report.metadata.fetch('modules')
            raise ArgumentError, "Missing #{top} source module" unless modules.key?(top)

            cpu = nested_cpu(modules)
            files = modules.to_h do |name, info|
              basename = "#{::CIRCT::Raise.underscore(name)}.rb"
              dir = maintain_directory_structure ? File.dirname(info.fetch('source')) : '.'
              relative = dir == '.' ? basename : File.join(dir, basename)
              relative = File.join('s1_top', relative) if cpu.include?(name)
              target = File.expand_path(relative, output_dir)
              raise ArgumentError, "Invalid Ruby source path #{relative}" unless target.start_with?("#{output_dir}/")

              [basename, relative]
            end
            written = raised.files_written.map { |path| File.basename(path) }.sort
            unless written == files.keys.sort && files.size == modules.size
              raise ArgumentError, 'SPARC64 module/file mismatch while raising Ruby'
            end
            raised.files_written.each { |path| mark_translation!(path) }

            metadata = {
              success: true, top: top, strict: strict, source_import: report.metadata,
              provenance: bundle.fetch(:provenance), raised_files: files.values.sort,
              import_diagnostics: result.diagnostics, raise_diagnostics: raised.diagnostics.map(&:message)
            }
            prepare_output_dir!
            result.files_written = raised.files_written.map do |path|
              target = File.join(output_dir, files.fetch(File.basename(path)))
              FileUtils.mkdir_p(File.dirname(target))
              FileUtils.cp(path, target)
              target
            end.sort
            result.manifest_path = File.join(output_dir, 'source_manifest.json')
            result.report_path = File.join(output_dir, 'import_report.json')
            FileUtils.cp(bundle.fetch(:manifest_path), result.manifest_path)
            File.write(result.report_path, JSON.pretty_generate(metadata) + "\n")
            result.success = true
          end

          # Fill the emitter's blank second line in the scratch tree. Keep
          # the original license text and all source coordinates intact.
          def mark_translation!(path)
            source = File.binread(path)
            magic = "# frozen_string_literal: true\n"
            unless source.start_with?("#{magic}\n")
              raise ArgumentError, "Unexpected Ruby header in #{File.basename(path)}"
            end

            File.binwrite(path, source.insert(magic.bytesize, MODIFICATION_NOTICE))
          end

          def emit_progress(message)
            if progress_callback.respond_to?(:call)
              progress_callback.call(message)
            else
              puts "SPARC64 import step: #{message}"
            end
          end

          def validate_source_inputs!
            raise ArgumentError, "SPARC64 reference tree not found: #{active_reference_root}" unless Dir.exist?(active_reference_root)
            raise ArgumentError, "SPARC64 top source file not found: #{active_top_file}" unless File.file?(active_top_file)
          end

          def candidate_verilog_files
            Dir.glob(File.join(active_reference_root, '**', '*')).sort.filter_map do |path|
              next unless File.file?(path)
              next unless verilog_source_file?(path)
              next if excluded_source_paths.include?(File.expand_path(path))

              File.expand_path(path)
            end
          end

          def full_reference_module_index_for_layout
            files = Dir.glob(File.join(active_reference_root, '**', '*')).sort.select do |path|
              File.file?(path) && verilog_source_file?(path) && module_defining_verilog_file?(path)
            end
            module_index(files)
          end

          def verilog_source_file?(path)
            %w[.v .sv .vh].include?(File.extname(path).downcase)
          end

          def board_peripheral_source?(path)
            absolute = File.expand_path(path)
            board_peripheral_prefixes.any? do |prefix|
              absolute.start_with?("#{File.expand_path(prefix)}/")
            end
          end

          def module_defining_verilog_file?(path)
            strip_comments(File.read(path)).match?(/\bmodule\s+[A-Za-z_][A-Za-z0-9_$]*\b/)
          end

          def duplicate_module_definitions(files)
            defs = Hash.new { |h, k| h[k] = [] }
            files.each do |path|
              strip_comments(File.read(path)).scan(/\bmodule\s+([A-Za-z_][A-Za-z0-9_$]*)\b/).flatten.each do |name|
                defs[name] << path
              end
            end
            defs.each_with_object({}) do |(name, paths), out|
              unique_paths = paths.uniq
              out[name] = unique_paths if unique_paths.length > 1
            end
          end

          def include_dirs_for_files(files)
            include_dirs = Set.new(default_header_search_dirs.map { |dir| File.expand_path(dir) })

            files.each do |path|
              source_dir = File.dirname(path)
              include_names(path).each do |include_name|
                if File.file?(File.join(source_dir, include_name))
                  include_dirs << source_dir
                  next
                end

                include_path = resolve_include_path(include_name)
                raise ArgumentError, "Unable to resolve include '#{include_name}' for #{source_relative_path(path)}" unless include_path

                include_dirs << File.dirname(include_path)
              end
            end

            include_dirs.to_a.sort
          end

          def header_dependency_paths(files)
            queue = Array(files).map { |path| File.expand_path(path) }
            visited = Set.new
            headers = Set.new

            until queue.empty?
              path = queue.shift
              next if visited.include?(path) || !File.file?(path)

              visited << path
              source_dir = File.dirname(path)
              include_names(path).each do |include_name|
                include_path = if File.file?(File.join(source_dir, include_name))
                                 File.expand_path(File.join(source_dir, include_name))
                               else
                                 resolve_include_path(include_name)
                               end
                next unless include_path
                next if headers.include?(include_path)

                headers << include_path
                queue << include_path
              end
            end

            headers.to_a.sort
          end

          def include_names(path)
            strip_comments(File.read(path)).scan(/^\s*`include\s+"([^"]+)"/).flatten.uniq
          end

          def resolve_include_path(include_name)
            return @resolved_include_cache[include_name] if @resolved_include_cache.key?(include_name)

            matches = Dir.glob(File.join(active_reference_root, '**', include_name)).sort.select { |path| File.file?(path) }
            @resolved_include_cache[include_name] = case matches.length
                                                    when 0 then nil
                                                    when 1 then File.expand_path(matches.first)
                                                    else
                                                      raise ArgumentError,
                                                            "Ambiguous include '#{include_name}' under #{active_reference_root}: #{matches.map { |path| source_relative_path(path) }.join(', ')}"
                                                    end
          end

          # Resolve an existing ancestor even when the leaf has yet to be
          # created. An alias to the reference or editable tree is protected too.
          def resolved_path(path)
            return File.realpath(path) if File.exist?(path) || File.symlink?(path)

            File.join(resolved_path(File.dirname(path)), File.basename(path))
          end

          def validate_workspace!(workspace)
            target = resolved_path(File.expand_path(workspace))
            [reference_root, RAISED_ROOT].each do |path|
              root = resolved_path(path)
              if target == root || target.start_with?("#{root}/")
                raise ArgumentError, 'SPARC64 workspace must be outside the reference and editable trees'
              end
            end
          end

          def require_new_stage!(path)
            return unless File.exist?(path) || File.symlink?(path)

            raise ArgumentError, "SPARC64 staging path already exists: #{path}"
          end

          def validate_output_paths!
            target = resolved_path(output_dir)
            protected_roots = [reference_root, RAISED_ROOT, workspace_dir].compact
            overlap = protected_roots.any? do |path|
              root = resolved_path(path)
              root == target || root.start_with?("#{target}/") || target.start_with?("#{root}/")
            end
            if overlap || File.symlink?(output_dir) || target == '/' || target == Dir.pwd || Dir.pwd.start_with?("#{target}/")
              raise ArgumentError, 'SPARC64 output must be separate from the reference, editable tree, workspace and working directory or its parents'
            end
          end

          def previous_output_entries!
            validate_output_paths!
            return [[], []] unless File.exist?(output_dir)
            raise ArgumentError, 'SPARC64 output is not a directory' unless File.directory?(output_dir)
            return [[], []] if Dir.empty?(output_dir)
            raise ArgumentError, 'SPARC64 output is not empty. Use --clean to replace a previous import.' unless clean_output

            # Do not recursively erase user-selected directories. Only remove
            # a complete, recognized export of this exact top. Never follow links.
            entries = Dir.glob('**/*', base: output_dir, flags: File::FNM_DOTMATCH) - ['.']
            paths = entries.map { |entry| File.join(output_dir, entry) }
            if paths.any? { |path| File.symlink?(path) }
              raise ArgumentError, 'SPARC64 output contains symbolic links'
            end
            reports = %w[import_report.json source_manifest.json]
            report, manifest = reports.map do |name|
              path = File.join(output_dir, name)
              JSON.parse(File.read(path)) if File.file?(path)
            end
            files = report['raised_files'] if report.is_a?(Hash)
            valid = files.is_a?(Array) && !files.empty? && files.all? { |name| name.is_a?(String) && name.end_with?('.rb') } &&
                    report['success'] == true && report['top'] == top && report.dig('source_import', 'dialect') == 'moore' &&
                    manifest.is_a?(Hash) && manifest['top'] == top && report['provenance'] == manifest
            directories, leaves = paths.partition { |path| File.directory?(path) }
            expected = valid && (reports + files).map { |name| File.join(output_dir, name) }
            unless valid && expected.sort == leaves.sort && leaves.all? { |path| File.file?(path) } &&
                   directories.all? { |dir| leaves.any? { |path| path.start_with?("#{dir}/") } }
              raise ArgumentError, "Refusing to clean unrelated or incomplete SPARC64 output for #{top}"
            end

            [leaves, directories]
          rescue JSON::ParserError
            raise ArgumentError, "Invalid previous SPARC64 output for #{top}"
          end

          def prepare_output_dir!
            # Recheck after the potentially long elaboration before replacing files.
            leaves, directories = previous_output_entries!
            leaves.each { |path| File.unlink(path) }
            directories.sort.reverse_each { |dir| Dir.rmdir(dir) }
            FileUtils.mkdir_p(output_dir)
          end

          def source_relative_path(path)
            root = File.expand_path(active_reference_root)
            absolute = File.expand_path(path)
            prefix = "#{root}/"
            return absolute.delete_prefix(prefix) if absolute.start_with?(prefix)

            File.basename(absolute)
          end

          def active_reference_root
            @prepared_reference_root || reference_root
          end

          def active_top_file
            @prepared_top_file || top_file
          end

          def prepare_import_source_tree!(workspace)
            raise ArgumentError, 'workspace is required when patches_dir is set' if workspace.to_s.strip.empty?

            staged_root = File.join(File.expand_path(workspace), 'patched_reference')
            return staged_root if @prepared_reference_root == staged_root && Dir.exist?(staged_root)

            copy_directory_contents(reference_root, staged_root)
            normalize_text_line_endings!(staged_root)

            patch_series_files(patches_dir).each do |patch_path|
              emit_progress("apply patch #{File.basename(patch_path)}")
              apply_patch_file!(staged_root, patch_path)
            end

            @prepared_reference_root = staged_root
            @prepared_top_file = File.join(staged_root, path_relative_to_root(top_file, reference_root))
            @resolved_include_cache = {}
            staged_root
          end

          def apply_patch_file!(root, patch_path)
            check_result = run_command(['patch', '--dry-run', '-p1', '-i', patch_path], chdir: root)
            unless check_result[:success]
              raise RuntimeError,
                    "Failed to validate SPARC64 patch #{File.basename(patch_path)}:\n#{check_result[:stderr]}"
            end

            apply_result = run_command(['patch', '-p1', '-i', patch_path], chdir: root)
            return if apply_result[:success]

            raise RuntimeError,
                  "Failed to apply SPARC64 patch #{File.basename(patch_path)}:\n#{apply_result[:stderr]}"
          end

          def run_command(cmd, chdir: nil)
            stdout, stderr, status = if chdir
              Open3.capture3(*cmd, chdir: chdir)
            else
              Open3.capture3(*cmd)
            end
            {
              success: status.success?,
              stdout: stdout,
              stderr: stderr,
              status: status.exitstatus,
              command: cmd.map { |arg| Shellwords.escape(arg.to_s) }.join(' ')
            }
          end

          def patch_series_files(root)
            Dir.glob(File.join(root, '**', '*'))
               .select { |path| File.file?(path) && %w[.patch .diff].include?(File.extname(path)) }
               .sort
          end

          def copy_directory_contents(source_dir, destination_dir)
            require_new_stage!(destination_dir)
            FileUtils.mkdir_p(destination_dir)
            Dir.children(source_dir).sort.each do |entry|
              next if entry == '.git'

              FileUtils.cp_r(File.join(source_dir, entry), destination_dir)
            end
          end

          def normalize_text_line_endings!(root)
            Dir.glob(File.join(root, '**', '*')).each do |path|
              next unless File.file?(path)
              next if binary_file?(path)

              data = File.binread(path)
              next unless data.include?("\r\n")

              File.binwrite(path, data.gsub("\r\n", "\n"))
            end
          end

          def binary_file?(path)
            File.binread(path, 1024).include?("\0")
          rescue StandardError
            true
          end

          def path_relative_to_root(path, root)
            expanded_path = File.expand_path(path)
            expanded_root = File.expand_path(root)
            prefix = "#{expanded_root}/"
            return expanded_path.delete_prefix(prefix) if expanded_path.start_with?(prefix)

            File.basename(expanded_path)
          end

          def normalize_patches_dir(value)
            return nil if value.nil? || value.to_s.strip.empty?

            expanded = File.expand_path(value)
            raise ArgumentError, "patches_dir not found: #{expanded}" unless Dir.exist?(expanded)

            expanded
          end

          def default_header_search_dirs
            DEFAULT_HEADER_SEARCH_DIRS.map { |path| remap_default_reference_path(path) }
          end

          def excluded_source_paths
            EXCLUDED_SOURCE_PATHS.map { |path| remap_default_reference_path(path) }
          end

          def board_peripheral_prefixes
            BOARD_PERIPHERAL_PREFIXES.map { |path| remap_default_reference_path(path) }
          end

          def remap_default_reference_path(path)
            absolute = File.expand_path(path)
            default_root = File.expand_path(DEFAULT_REFERENCE_ROOT)
            active_root = File.expand_path(active_reference_root)
            prefix = "#{default_root}/"
            return absolute unless active_root != default_root
            return absolute unless absolute.start_with?(prefix)

            File.join(active_root, absolute.delete_prefix(prefix))
          end

          def underscore_module_name(name)
            name.to_s
                .gsub('::', '_')
                .gsub(/([A-Z]+)([A-Z][a-z])/, '\\1_\\2')
                .gsub(/([a-z\d])([A-Z])/, '\\1_\\2')
                .tr('.', '_')
                .downcase
                .gsub(/[^a-z0-9_]/, '_')
          end

          def module_index(files)
            files.each_with_object({}) do |path, acc|
              text = strip_comments(File.read(path))
              text.scan(/\bmodule\s+([A-Za-z_][A-Za-z0-9_$]*)\b/).flatten.each do |name|
                acc[name] ||= path
              end
            end
          end

          def module_reference_graph(files)
            files.each_with_object(Hash.new { |h, k| h[k] = [] }) do |path, acc|
              text = strip_comments(File.read(path))
              text.scan(/\bmodule\s+([A-Za-z_][A-Za-z0-9_$]*)\b(.*?)\bendmodule\b/m) do |mod_name, body|
                body.scan(/\b([A-Za-z_][A-Za-z0-9_$]*)\s*(?:#\s*(?:\([^;]*?\)|\d+))?\s+([A-Za-z_][A-Za-z0-9_$]*)\s*\(/m) do |target, _inst_name|
                  next if INSTANCE_KEYWORDS.include?(target)
                  next if target == 'endcase'

                  acc[mod_name] << target unless acc[mod_name].include?(target)
                end
              end
            end
          end

          def module_closure(start, graph)
            seen = {}
            queue = [start.to_s]
            until queue.empty?
              current = queue.shift
              next if seen[current]

              seen[current] = true
              Array(graph[current]).each { |child| queue << child }
            end
            seen.keys
          end

          def ordered_module_paths(start, graph, module_paths)
            visited = {}
            ordered = []

            visit = lambda do |mod_name|
              return if visited[mod_name]

              visited[mod_name] = true
              Array(graph[mod_name]).each { |child| visit.call(child) if module_paths.key?(child) }
              ordered << module_paths.fetch(mod_name) if module_paths.key?(mod_name)
            end

            visit.call(start.to_s)
            ordered.uniq
          end

          def strip_comments(text)
            text
              .gsub(%r{//.*$}, '')
              .gsub(%r{/\*.*?\*/}m, '')
          end
        end
      end
    end
  end
end
