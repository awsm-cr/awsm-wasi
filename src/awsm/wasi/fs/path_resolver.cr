require "./directory"

module Awsm::WASI::FS
  # Resolves guest paths beneath a base directory.
  #
  # Each component is looked up on its own through a `Directory` capability.
  # `..` pops back to a directory that is already open and symbolic links are
  # expanded here rather than by the host, so no sequence of components, links
  # or concurrent renames can name anything outside the base.
  module PathResolver
    MAX_SYMLINKS   =   40
    MAX_PATH_BYTES = 4096
    MAX_DEPTH      =  256
    MAX_EXPANSION  = 4096
    private alias DirectoryStack = Array(Directory)

    # Result of a lookup: *name* inside *parent*, or *parent* itself when
    # *name* is nil. *must_be_directory* is set by a trailing slash.
    # *parent* is only valid inside the block given to `.resolve`.
    record Target, parent : Directory, name : String?, must_be_directory : Bool do
      # Attributes of the target, which must be a directory after a trailing slash.
      def stat : Metadata
        found = (entry = name) ? parent.stat(entry) : parent.stat
        raise SystemError.new(ErrorCode::NotDirectory) if must_be_directory && !found.type.directory?
        found
      end

      # Name of the entry; raises *code* when the path names the directory itself.
      def name!(code : ErrorCode = ErrorCode::Invalid) : String
        name || raise SystemError.new(code)
      end
    end

    # Yields the `Target` for *path*. A symbolic link in the last component is
    # expanded when *follow* is true, or when a trailing slash demands a directory
    # and *slash_follows* is true.
    def self.resolve(base : Directory, path : String, follow : Bool, slash_follows : Bool = true, & : Target -> T) : T forall T
      stack = DirectoryStack.new
      pending = Deque(String).new
      trailing = push_components(pending, path)
      links = 0
      begin
        while component = pending.shift?
          current = stack.last? || base
          case component
          when "."  then next
          when ".." then leave(stack); next
          end
          last = pending.empty?
          if last && !(follow || (trailing && slash_follows))
            return yield Target.new(current, component, trailing)
          end
          if last
            type = entry_type(current, component)
            unless type.try(&.symbolic_link?)
              return yield Target.new(current, component, trailing)
            end
          else
            begin
              enter(stack, current, component)
              next
            rescue ex : SystemError
              raise ex unless ex.code.loop? || ex.code.not_directory?
              raise ex unless entry_type(current, component).try(&.symbolic_link?)
            end
          end
          links += 1
          raise SystemError.new(ErrorCode::Loop) if links > MAX_SYMLINKS
          target = current.readlink(component)
          expand(pending, target)
          trailing ||= last && target.ends_with?('/')
        end
        yield Target.new(stack.last? || base, nil, true)
      ensure
        stack.each(&.close)
      end
    end

    # Validates and splits *path*; returns whether it ends in a slash.
    private def self.push_components(pending : Deque(String), path : String) : Bool
      raise SystemError.new(ErrorCode::NoEntry) if path.empty?
      validate(path)
      path.split('/', remove_empty: true) { |part| pending << part }
      path.ends_with?('/')
    end

    # Rejects paths no backend may see: absolute, oversized, or not valid text.
    def self.validate(path : String) : Nil
      raise SystemError.new(ErrorCode::NameTooLong) if path.bytesize > MAX_PATH_BYTES
      raise SystemError.new(ErrorCode::IllegalByteSequence) unless path.valid_encoding?
      raise SystemError.new(ErrorCode::Invalid, "path contains NUL") if path.to_slice.includes?(0_u8)
      raise SystemError.new(ErrorCode::NotPermitted, "absolute path") if path.starts_with?('/')
    end

    private def self.expand(pending : Deque(String), target : String) : Nil
      raise SystemError.new(ErrorCode::NoEntry) if target.empty?
      validate(target)
      parts = target.split('/', remove_empty: true)
      raise SystemError.new(ErrorCode::NameTooLong) if pending.size + parts.size > MAX_EXPANSION
      parts.reverse_each { |part| pending.unshift(part) }
    end

    private def self.enter(stack : DirectoryStack, current : Directory, name : String) : Nil
      raise SystemError.new(ErrorCode::NameTooLong) if stack.size >= MAX_DEPTH
      stack << current.open_directory(name)
    end

    private def self.leave(stack : DirectoryStack) : Nil
      directory = stack.pop? || raise SystemError.new(ErrorCode::NotPermitted, "path escapes its base directory")
      directory.close
    end

    private def self.entry_type(directory : Directory, name : String) : FileType?
      directory.stat(name).type
    rescue ex : SystemError
      raise ex unless ex.code.no_entry?
      nil
    end
  end
end
