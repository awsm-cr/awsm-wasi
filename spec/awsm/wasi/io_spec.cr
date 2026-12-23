require "../../spec_helper"

describe "Awsm::WASI::IO" do
  describe "InputStream" do
    it "reads from an IO" do
      io = ::IO::Memory.new("Hello, World!")
      stream = Awsm::WASI::IO::InputStream.new(io)

      result = stream.read(5_u64)
      result.ok?.should be_true
      String.new(result.unwrap).should eq("Hello")
    end

    it "reads all available data" do
      io = ::IO::Memory.new("Test")
      stream = Awsm::WASI::IO::InputStream.new(io)

      result = stream.read(100_u64)
      result.ok?.should be_true
      String.new(result.unwrap).should eq("Test")
    end

    it "blocking_read reads exact bytes" do
      io = ::IO::Memory.new("Hello, World!")
      stream = Awsm::WASI::IO::InputStream.new(io)

      result = stream.blocking_read(5_u64)
      result.ok?.should be_true
      String.new(result.unwrap).should eq("Hello")
    end

    it "blocking_read returns error on EOF" do
      io = ::IO::Memory.new("Hi")
      stream = Awsm::WASI::IO::InputStream.new(io)

      result = stream.blocking_read(10_u64)
      result.err?.should be_true
      result.unwrap_err.should eq(Awsm::WASI::StreamError::Closed)
    end

    it "skips bytes" do
      io = ::IO::Memory.new("Hello, World!")
      stream = Awsm::WASI::IO::InputStream.new(io)

      skip_result = stream.skip(7_u64)
      skip_result.ok?.should be_true

      read_result = stream.read(5_u64)
      String.new(read_result.unwrap).should eq("World")
    end

    it "closes the stream" do
      io = ::IO::Memory.new("Test")
      stream = Awsm::WASI::IO::InputStream.new(io)

      stream.closed?.should be_false
      stream.close
      stream.closed?.should be_true
    end
  end

  describe "OutputStream" do
    it "writes to an IO" do
      io = ::IO::Memory.new
      stream = Awsm::WASI::IO::OutputStream.new(io)

      data = "Hello".to_slice
      result = stream.write(data)
      result.ok?.should be_true
      result.unwrap.should eq(5_u64)

      io.to_s.should eq("Hello")
    end

    it "blocking_write writes all data and flushes" do
      io = ::IO::Memory.new
      stream = Awsm::WASI::IO::OutputStream.new(io)

      data = "World".to_slice
      result = stream.blocking_write(data)
      result.ok?.should be_true
      result.unwrap.should eq(5_u64)

      io.to_s.should eq("World")
    end

    it "flushes the stream" do
      io = ::IO::Memory.new
      stream = Awsm::WASI::IO::OutputStream.new(io)

      stream.write("Test".to_slice)
      result = stream.flush
      result.ok?.should be_true

      io.to_s.should eq("Test")
    end

    it "closes the stream" do
      io = ::IO::Memory.new
      stream = Awsm::WASI::IO::OutputStream.new(io)

      stream.closed?.should be_false
      stream.close
      stream.closed?.should be_true
    end
  end
end
