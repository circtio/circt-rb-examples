# frozen_string_literal: true

require 'digest'
require 'fileutils'
require 'json'
require 'tmpdir'
require 'rhdl'
require 'rhdl/codegen/source/component_tree'

require_relative '../import/system_importer'
require_relative 'import_patch_set'

module RHDL
  module Examples
    module SPARC64
      module Integration
        module ImportLoader
          DEFAULT_IMPORT_DIR = File.join(Import::SystemImporter::RAISED_ROOT, Import::SystemImporter::DEFAULT_TOP)
          DEFAULT_BUILD_CACHE_ROOT = File.expand_path('../tmp/sparc64_import_trees', RHDL::Examples.root).freeze
          DEFAULT_REFERENCE_ROOT = Import::SystemImporter::DEFAULT_REFERENCE_ROOT
          DEFAULT_IMPORT_TOP = 's1_top'
          DEFAULT_IMPORT_TOP_FILE = File.join(DEFAULT_REFERENCE_ROOT, 'os2wb', 's1_top.v').freeze

          class << self
            def source_import_dir(top: DEFAULT_IMPORT_TOP)
              raise ArgumentError, "Unsupported SPARC64 top #{top.inspect}" unless %w[s1_top W1].include?(top.to_s)

              top.to_s == 'W1' ? Import::SystemImporter::RAISED_ROOT : DEFAULT_IMPORT_DIR
            end

            def resolve_import_dir(import_dir: nil)
              File.expand_path(import_dir || DEFAULT_IMPORT_DIR)
            end

            def loaded_from
              @loaded_tree&.first
            end

            def component_dir(import_dir: nil, fast_boot: true, build_cache_root: DEFAULT_BUILD_CACHE_ROOT,
                              reference_root: DEFAULT_REFERENCE_ROOT, import_top: DEFAULT_IMPORT_TOP,
                              import_top_file: nil, importer_class: Import::SystemImporter)
              return resolve_import_dir(import_dir: import_dir) if import_dir
              if fast_boot && importer_class == Import::SystemImporter &&
                 reference_root == DEFAULT_REFERENCE_ROOT && import_top_file.nil?
                return source_import_dir(top: import_top)
              end

              build_import_dir(build_cache_root: build_cache_root, reference_root: reference_root,
                               import_top: import_top, import_top_file: import_top_file,
                               fast_boot: fast_boot, importer_class: importer_class)
            end

            def load_component_class(top: 'S1Top', import_top: nil, **options)
              resolved_import_dir = component_dir(import_top: import_top || default_import_top(top), **options)
              namespace = load_tree!(import_dir: resolved_import_dir)
              component = namespace.const_get(top.to_s, false)
              yield resolved_import_dir if block_given?
              component
            end

            def build_import_dir(build_cache_root: DEFAULT_BUILD_CACHE_ROOT,
                                 reference_root: DEFAULT_REFERENCE_ROOT,
                                 import_top: DEFAULT_IMPORT_TOP,
                                 import_top_file: nil,
                                 fast_boot: true,
                                 patches_dir: nil,
                                 importer_class: Import::SystemImporter)
              resolved_reference_root = File.expand_path(reference_root)
              resolved_top_file = File.expand_path(import_top_file || default_import_top_file(reference_root: resolved_reference_root, import_top: import_top))
              resolved_patches_dir = ImportPatchSet.patches_dir(fast_boot: fast_boot, override: patches_dir)
              cache_path = File.join(File.expand_path(build_cache_root), build_digest(
                reference_root: resolved_reference_root,
                import_top: import_top,
                import_top_file: resolved_top_file,
                patches_dir: resolved_patches_dir,
                patch_files: ImportPatchSet.patch_files(fast_boot: fast_boot, override: patches_dir)
              ))
              FileUtils.mkdir_p(File.expand_path(build_cache_root))
              File.open("#{cache_path}.lock", 'a') do |lock|
                lock.flock(File::LOCK_EX)
                # A damaged entry may now contain user edits. Leave it in
                # place and publish to the next free slot under the same lock.
                build_dir = cache_path
                slot = 0
                while File.exist?(build_dir) || File.symlink?(build_dir)
                  return build_dir if import_tree_ready?(build_dir)

                  slot += 1
                  build_dir = "#{cache_path}-#{slot}"
                end

                # A failed import must not leave a partial directory that a
                # later run could mistake for user files or a complete cache.
                Dir.mktmpdir('import-', File.dirname(build_dir)) do |scratch|
                  output = File.join(scratch, 'tree')
                  importer = importer_class.new(
                    reference_root: resolved_reference_root,
                    top: import_top,
                    top_file: resolved_top_file,
                    output_dir: output,
                    keep_workspace: false,
                    clean_output: false,
                    strict: true,
                    patches_dir: resolved_patches_dir,
                    progress: ->(_message) {}
                  )
                  result = importer.run
                  unless result.success?
                    raise RuntimeError, "Unable to build SPARC64 import tree at #{build_dir}: #{Array(result.diagnostics).join("\n")}"
                  end
                  receipt = tree_receipt(output, File.basename(build_dir))
                  raise 'Invalid SPARC64 import output' unless receipt

                  File.open(File.join(output, '.complete'), 'wx') { |file| file.write(receipt) }
                  File.rename(output, build_dir)
                end
                build_dir
              end
            end

            def load_tree!(import_dir: nil)
              resolved = resolve_import_dir(import_dir: import_dir)
              raise ArgumentError, "SPARC64 import directory not found: #{resolved}" unless Dir.exist?(resolved)
              # A successful import publishes a complete class table. Keep
              # just the last immutable, content-addressed build in memory.
              previous = @loaded_tree
              return previous.last if previous && previous.first == resolved && import_tree_ready?(resolved)

              namespace = RHDL::Codegen::Source::ComponentTree.load(resolved)
              @loaded_tree = [resolved, namespace].freeze
              namespace
            end

            private

            def build_digest(reference_root:, import_top:, import_top_file:, patches_dir:, patch_files:)
              shared_import_pipeline = $LOAD_PATH.flat_map do |lib|
                Dir.glob('rhdl/{cli/tasks/import_task,codegen/circt/**/*}.{rb,py}', base: lib).map do |path|
                  File.realpath(path, lib)
                end
              end.uniq.sort
              sources = Dir.glob(File.join(reference_root, '**/*')).select { |path| File.file?(path) }
              sources << import_top_file if File.file?(import_top_file)
              sources.concat(Import::SourceBundle::INPUTS)
              patch_digests = Array(patch_files).map do |path|
                [path, Digest::SHA256.file(path).hexdigest]
              end
              Digest::SHA256.hexdigest(
                JSON.generate(
                  reference_root: reference_root,
                  strict: true,
                  source_files: sources.uniq.sort.map { |path| [path, Digest::SHA256.file(path).hexdigest] },
                  import_top: import_top,
                  import_top_file: import_top_file,
                  patches_dir: patches_dir,
                  patch_files: patch_digests,
                  importer_sha: Digest::SHA256.file(File.expand_path('../import/system_importer.rb', __dir__)).hexdigest,
                  helper_sha: Digest::SHA256.file(__FILE__).hexdigest,
                  shared_import_pipeline: shared_import_pipeline.map do |path|
                    [path, Digest::SHA256.file(path).hexdigest]
                  end
                )
              )
            end

            def default_import_top(class_name)
              return 'W1' if class_name.to_s == 'W1'

              class_name.to_s.split('::').last
                        .gsub(/([a-z\d])([A-Z])/, '\1_\2')
                        .downcase
            end

            def default_import_top_file(reference_root:, import_top:)
              return File.join(reference_root, 'Top', 'W1.v') if import_top.to_s == 'W1'

              File.join(reference_root, 'os2wb', "#{import_top}.v")
            end

            def import_tree_ready?(root)
              marker = File.join(root, '.complete')
              !File.symlink?(root) && !File.symlink?(marker) && File.file?(marker) &&
                File.read(marker) == tree_receipt(root, File.basename(root))
            rescue Errno::ENOENT
              false
            end

            def tree_receipt(root, key)
              return if File.symlink?(root)

              files = Dir.glob('**/*', base: root, flags: File::FNM_DOTMATCH).sort.filter_map do |name|
                path = File.join(root, name)
                return if File.symlink?(path)
                next if name == '.complete' || File.directory?(path)
                return unless File.file?(path)

                [name, Digest::SHA256.file(path).hexdigest]
              end
              return unless files.any? { |name, _| name.end_with?('.rb') }

              Digest::SHA256.hexdigest(JSON.generate([key, files]))
            end
          end
        end
      end
    end
  end
end
