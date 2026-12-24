module Awsm::WASI::Preview1
  # :nodoc:
  module Environment
    def args_get(argv : UInt32, argv_buf : UInt32) : Nil
      write_strings(context.config.args, argv, argv_buf)
    end

    def args_sizes_get(argc : UInt32, argv_buf_size : UInt32) : Nil
      write_sizes(context.config.args, argc, argv_buf_size)
    end

    def environ_get(environ : UInt32, environ_buf : UInt32) : Nil
      write_strings(variables, environ, environ_buf)
    end

    def environ_sizes_get(environc : UInt32, environ_buf_size : UInt32) : Nil
      write_sizes(variables, environc, environ_buf_size)
    end

    private def variables : Array(String)
      context.config.env.map { |key, value| "#{key}=#{value}" }
    end

    private def write_sizes(strings : Array(String), count : UInt32, size : UInt32) : Nil
      memory.write(count, strings.size.to_u32)
      memory.write(size, strings.sum(0_u32) { |string| string.bytesize.to_u32 + 1 })
    end

    # Writes NUL-terminated strings to *buffer* and their addresses to *pointers*.
    private def write_strings(strings : Array(String), pointers : UInt32, buffer : UInt32) : Nil
      memory.check(pointers, strings.size.to_u64 * 4)
      strings.each_with_index do |string, index|
        memory.write(pointers + index * 4, buffer)
        bytes = Bytes.new(string.bytesize + 1)
        string.to_slice.copy_to(bytes)
        memory.write(buffer, bytes)
        buffer &+= bytes.size
      end
    end
  end
end
