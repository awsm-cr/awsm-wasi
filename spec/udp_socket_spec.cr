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

describe Sockets::UDPSocket do
  it "leaves datagrams to others once nobody waits for a call" do
    socket = Sockets::UDPSocket.new(VSock::UDP.system, Socket::Family::INET)
    sender = UDPSocket.new
    begin
      socket.bind(Socket::IPAddress.new("127.0.0.1", 0))
      abandoned = false
      ended = Channel(Sockets::UDPSocket::Datagram?).new(1)
      spawn { ended.send(socket.receive { abandoned }) }
      Fiber.yield
      abandoned = true

      sender.send("hi", socket.local_address)
      datagram = socket.receive { false }
      String.new(datagram.not_nil!.data).should eq "hi"
      ended.receive.should be_nil
    ensure
      sender.close
      socket.close
    end
  end

  it "ends an abandoned call without a datagram" do
    socket = Sockets::UDPSocket.new(VSock::UDP.system, Socket::Family::INET)
    begin
      socket.bind(Socket::IPAddress.new("127.0.0.1", 0))
      calls = 0
      socket.receive { (calls += 1) > 1 }.should be_nil
    ensure
      socket.close
    end
  end
end
