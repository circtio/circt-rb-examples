# frozen_string_literal: true

require 'fileutils'
require 'rhdl/codegen/atomic_file'

module RHDL
  module Examples
    module AO486
      module Import
        # A retained workspace and a Ruby output directory can both contain
        # other files. Check the whole set of destinations before replacing any.
        class ProjectFiles
          def initialize(root)
            raise ArgumentError, "Refusing symlink: #{root}" if File.symlink?(root)

            @root = root
          end

          def path(name)
            target = @root
            name.split('/').each do |part|
              raise ArgumentError, "Unsafe output name: #{name}" if ['', '.', '..'].include?(part)

              target = File.join(target, part)
              raise ArgumentError, "Refusing symlink: #{target}" if File.symlink?(target)
            end
            raise ArgumentError, "Expected a regular file: #{target}" if File.exist?(target) && !File.file?(target)

            target
          end

          def check!(names, previous:)
            (names | previous).each do |name|
              target = path(name)
              next if previous.include?(name) || !File.exist?(target)

              raise ArgumentError, "Refusing to replace unrelated file: #{target}"
            end
          end

          def write(name, contents)
            target = path(name)
            FileUtils.mkdir_p(File.dirname(target))
            RHDL::Codegen::AtomicFile.write(target) { |io| io.binmode.write(contents) }
            target
          end

          def stage(inputs, wrapper:, header:, include_files: inputs.keys, normalize: [])
            text = ([header] + include_files.map { |file| %(`include "#{file}") }).join("\n") + "\n"
            target = path(wrapper)
            names = inputs.keys + [wrapper]
            previous = File.file?(target) && File.binread(target) == text ? names : []
            check!(names, previous: previous)
            inputs.each do |file, source|
              bytes = File.binread(source)
              bytes = bytes.gsub("\r\n", "\n") if normalize.include?(file)
              write(file, bytes)
            end
            write(wrapper, text)
          end
        end
      end
    end
  end
end
