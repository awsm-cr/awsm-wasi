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

describe "a configuration that does not allow looking up names" do
  it "sends no query, but still accepts addresses" do
    config = Awsm::WASI::Config.new
    config.tcp = VSock::TCP.memory
    host = Awsm::WASI::Host.new(config)
    lookup = ->(name : String) { Awsm::WASI::Bindings::SocketInterfaces.resolve(host, name) }
    lookup.call("localhost").should_not be_empty
    config.allow_name_lookup = false
    denied { lookup.call("localhost") }
    lookup.call("192.0.2.1").map(&.address).should eq ["192.0.2.1"]
  end
end

describe "a TCP socket on a vsock network" do
  it "connects from the address it is bound to" do
    network = VSock::TCP.memory
    listener = Sockets::TCPSocket.new(network, Socket::Family::INET)
    listener.bind(Socket::IPAddress.new("127.0.0.1", 0))
    listener.listen
    client = Sockets::TCPSocket.new(network, Socket::Family::INET)
    client.bind(Socket::IPAddress.new("127.0.0.1", 0))
    source = client.local_address
    client.connect(listener.local_address)
    client.local_address.should eq source
    listener.accept.remote_address.should eq source
    {client, listener}.each(&.close)
  end
end
