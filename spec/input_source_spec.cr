require "./spec_helper"

# Loses what it announces to another reader, once.
private class ContestedSource < Awsm::WASI::InputSource
  getter stolen = Bytes.empty

  def ready? : Bool
    ready = super
    if ready && @stolen.empty?
      @stolen = Bytes.new(3)
      try_read(@stolen)
    end
    ready
  end
end

describe Awsm::WASI::InputSource do
  it "waits for more when another reader took what was there" do
    reader, writer = IO.pipe
    source = ContestedSource.new(reader)
    writer.write("one".to_slice)
    result = Channel(String).new(1)
    spawn do
      buffer = Bytes.new(3)
      count = source.read(buffer)
      result.send(String.new(buffer[0, count]))
    end
    until source.stolen == "one".to_slice
      Fiber.yield
    end
    writer.write("two".to_slice)
    result.receive.should eq "two"
  ensure
    writer.try(&.close)
    reader.try(&.close)
  end
end
