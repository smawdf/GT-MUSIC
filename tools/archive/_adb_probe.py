import socket
try:
    s=socket.create_connection(('127.0.0.1',5555),3)
    s.sendall(b'0028host:version')
    s.settimeout(3)
    print('resp', s.recv(64))
except Exception as e:
    print('err', repr(e))
