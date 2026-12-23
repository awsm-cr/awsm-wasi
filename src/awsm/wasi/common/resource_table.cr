module Awsm::WASI
  # Resource table for managing WASI resources
  #
  # In WASI, resources are opaque handles that refer to host-managed objects
  # such as file descriptors, streams, directories, and sockets. The resource
  # table provides a mapping from handles (unsigned integers) to the actual
  # resource objects.
  #
  # ## Thread Safety
  #
  # When compiled with multithreading support (`-Dmt`), operations are
  # automatically synchronized using a mutex to ensure thread safety.
  #
  # ## Usage
  #
  # ```
  # # Create a resource table for file descriptors
  # table = WASI::ResourceTable(FileDescriptor).new
  #
  # # Add a resource and get its handle
  # fd = FileDescriptor.new(...)
  # handle = table.add(fd)
  #
  # # Retrieve a resource by handle
  # if fd = table.get(handle)
  #   # Use the resource
  # end
  #
  # # Remove a resource when done
  # table.remove(handle)
  # ```
  class ResourceTable(T)
    @next_handle : UInt32
    @resources : Hash(UInt32, T)

    {% if flag?(:mt) %}
      @mutex : Mutex

      def with_lock(&block)
        @mutex.synchronize { yield }
      end
    {% else %}
      def with_lock(&block)
        yield
      end
    {% end %}

    # Create a new resource table
    #
    # Handles start at 1, as 0 is reserved for invalid/null handles.
    def initialize
      @next_handle = 1_u32 # Start at 1, 0 is reserved/invalid
      @resources = {} of UInt32 => T

      {% if flag?(:mt) %}
        @mutex = Mutex.new
      {% end %}
    end

    # Add a resource to the table and return its handle
    #
    # The handle is a monotonically increasing unsigned integer that
    # uniquely identifies the resource within this table.
    #
    # ```
    # handle = table.add(my_resource) # => 1
    # ```
    def add(resource : T) : UInt32
      with_lock do
        handle = @next_handle
        @next_handle += 1
        @resources[handle] = resource
        handle
      end
    end

    # Get a resource by handle, returning `nil` if not found
    #
    # ```
    # if resource = table.get(handle)
    #   # Use resource
    # else
    #   # Handle not found
    # end
    # ```
    def get(handle : UInt32) : T?
      with_lock do
        @resources[handle]?
      end
    end

    # Get a resource by handle, raising if not found
    #
    # Use this when you expect the handle to be valid and want to
    # fail fast if it's not.
    #
    # ```
    # resource = table.get!(handle) # Raises if handle is invalid
    # ```
    def get!(handle : UInt32) : T
      with_lock do
        resource = @resources[handle]?
        raise "Invalid resource handle: #{handle}" unless resource
        resource
      end
    end

    # Remove a resource from the table by handle
    #
    # Returns the removed resource, or `nil` if the handle wasn't found.
    # This is typically used when closing or destroying a resource.
    #
    # ```
    # if resource = table.remove(handle)
    #   resource.close # Clean up the resource
    # end
    # ```
    def remove(handle : UInt32) : T?
      with_lock do
        @resources.delete(handle)
      end
    end

    # Check if a handle exists in the table
    #
    # ```
    # table.has?(handle) # => true or false
    # ```
    def has?(handle : UInt32) : Bool
      with_lock do
        @resources.has_key?(handle)
      end
    end

    # Get the number of resources currently in the table
    #
    # ```
    # table.size # => 3
    # ```
    def size : Int32
      with_lock do
        @resources.size
      end
    end

    # Remove all resources from the table
    #
    # Note: This does not call any cleanup methods on the resources.
    # Callers should ensure proper resource cleanup before clearing.
    #
    # ```
    # table.clear
    # ```
    def clear
      with_lock do
        @resources.clear
      end
    end
  end
end
