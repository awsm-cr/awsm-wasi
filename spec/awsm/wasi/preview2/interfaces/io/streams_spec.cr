require "../../../../../spec_helper"

describe Awsm::WASI::Preview2::Interfaces::IO::InputStream do
  describe "#read" do
    it "reads data from the underlying IO" do
      io = IO::Memory.new("Hello, World!")
      stream = Awsm::WASI::Preview2::Interfaces::IO::InputStream.new(0_u32, io)

      result = stream.read(5_u64)

      result.ok?.should be_true
      String.new(result.unwrap).should eq("Hello")
    end

    it "returns error when IO fails" do
      io = IO::Memory.new
      io.close
      stream = Awsm::WASI::Preview2::Interfaces::IO::InputStream.new(0_u32, io)

      result = stream.read(10_u64)

      result.err?.should be_true
      result.unwrap_err.should eq(Awsm::WASI::StreamError::LastOperationFailed)
    end

    it "handles EOF gracefully" do
      io = IO::Memory.new("Hi")
      stream = Awsm::WASI::Preview2::Interfaces::IO::InputStream.new(0_u32, io)

      result = stream.read(10_u64)

      result.ok?.should be_true
      String.new(result.unwrap).should eq("Hi")
    end
  end

  describe "#blocking_read" do
    it "reads data from the underlying IO" do
      io = IO::Memory.new("Test data")
      stream = Awsm::WASI::Preview2::Interfaces::IO::InputStream.new(0_u32, io)

      result = stream.blocking_read(4_u64)

      result.ok?.should be_true
      String.new(result.unwrap).should eq("Test")
    end
  end
end

describe Awsm::WASI::Preview2::Interfaces::IO::OutputStream do
  describe "#write" do
    it "writes data to the underlying IO" do
      io = IO::Memory.new
      stream = Awsm::WASI::Preview2::Interfaces::IO::OutputStream.new(1_u32, io)

      data = "Hello, World!".to_slice
      result = stream.write(data)

      result.ok?.should be_true
      result.unwrap.should eq(13_u64)
      io.to_s.should eq("Hello, World!")
    end

    it "returns error when IO fails" do
      io = IO::Memory.new
      io.close
      stream = Awsm::WASI::Preview2::Interfaces::IO::OutputStream.new(1_u32, io)

      data = "test".to_slice
      result = stream.write(data)

      result.err?.should be_true
      result.unwrap_err.should eq(Awsm::WASI::StreamError::LastOperationFailed)
    end
  end

  describe "#blocking_write" do
    it "writes all data to the underlying IO" do
      io = IO::Memory.new
      stream = Awsm::WASI::Preview2::Interfaces::IO::OutputStream.new(1_u32, io)

      data = "Full write".to_slice
      result = stream.blocking_write(data)

      result.ok?.should be_true
      io.to_s.should eq("Full write")
    end
  end

  describe "#flush" do
    it "flushes the underlying IO" do
      io = IO::Memory.new
      stream = Awsm::WASI::Preview2::Interfaces::IO::OutputStream.new(1_u32, io)

      result = stream.flush

      result.ok?.should be_true
    end

    it "succeeds even on closed IO::Memory (no-op flush)" do
      # Note: IO::Memory#flush is a no-op that never fails
      io = IO::Memory.new
      io.close
      stream = Awsm::WASI::Preview2::Interfaces::IO::OutputStream.new(1_u32, io)

      result = stream.flush

      # Flush succeeds because IO::Memory#flush doesn't check closed state
      result.ok?.should be_true
    end
  end
end
