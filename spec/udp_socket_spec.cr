require "spec"
require "../src/awsm-wasi"

private alias Sockets = Awsm::WASI::Sockets

describe Sockets::UDPBackend do
  # Linux takes back a port that it chose when a socket is disconnected.
  it "keeps its port when the peer changes" do
    backend = Sockets::UDPBackend.open(VSock::UDP.system, Socket::IPAddress.new("0.0.0.0", 0))
    begin
      port = backend.local_address.port
      port.should_not eq 0
      {4321, 4322}.each do |remote|
        backend.connect(Socket::IPAddress.new("127.0.0.1", remote))
        backend.local_address.should eq Socket::IPAddress.new("127.0.0.1", port)
      end
      2.times do
        backend.disconnect
        backend.local_address.port.should eq port
      end

      # Anyone can reach it there again.
      sender = UDPSocket.new
      sender.send("hi", Socket::IPAddress.new("127.0.0.1", port))
      buffer = Bytes.new(9)
      count, _ = backend.receive(buffer)
      String.new(buffer[0, count]).should eq "hi"
      sender.close
    ensure
      backend.close
    end
  end
end
