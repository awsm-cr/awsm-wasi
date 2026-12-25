require "spec"
require "../src/awsm-wasi"

private alias Sockets = Awsm::WASI::Sockets

private def denied(&) : Nil
  expect_raises(Awsm::WASI::SystemError) { yield }.code.should eq Awsm::WASI::ErrorCode::Access
end

describe "a configuration that does not allow listening" do
  anywhere = Socket::IPAddress.new("0.0.0.0", 0)
  loopback = Socket::IPAddress.new("127.0.0.1", 0)

  it "lets TCP sockets connect, but not wait for connections" do
    network = VSock::TCP.memory
    listener = Sockets::TCPSocket.new(network, Socket::Family::INET)
    listener.bind(loopback)
    listener.listen
    client = Sockets::TCPSocket.new(network, Socket::Family::INET, allow_listen: false)
    denied { client.bind(loopback) }
    denied { client.bind(anywhere) }
    denied { client.listen }
    client.connect(listener.local_address)
    client.connected?.should be_true
    {client, listener}.each(&.close)
  end

  it "lets UDP sockets send, but not choose where they are reached" do
    network = VSock::UDP.memory
    receiver = Sockets::UDPSocket.new(network, Socket::Family::INET)
    receiver.bind(loopback)
    sender = Sockets::UDPSocket.new(network, Socket::Family::INET, allow_listen: false)
    denied { sender.bind(loopback) }
    denied { sender.bind(Socket::IPAddress.new("0.0.0.0", 4321)) }
    sender.bind(anywhere)
    sender.send("hi".to_slice, receiver.local_address)
    String.new(receiver.receive.data).should eq "hi"
    {sender, receiver}.each(&.close)
  end
end
