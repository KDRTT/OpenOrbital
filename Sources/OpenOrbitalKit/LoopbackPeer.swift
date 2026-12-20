import Darwin

/// Who opened the other end of a loopback TCP connection (task A6, "same user only").
///
/// A TCP socket carries no peer credentials (`LOCAL_PEERCRED` and `LOCAL_PEERTOKEN` exist only for Unix sockets). The
/// kernel's table of TCP connections does say which user created each socket: the public `sysctl` `net.inet.tcp.pcblist64`
/// (the one `netstat` reads; `struct xtcpcb64`, `xsocket64.so_uid`, all in the macOS SDK's `netinet/tcp_var.h`,
/// `netinet/in_pcb.h` and `sys/socketvar.h`). The client's socket is the entry whose local port is the client's port and
/// whose foreign port is ours, both on 127.0.0.1. It gives the user, not the process: telling which app connected needs
/// the socket of stage E/F (`LOCAL_PEERTOKEN`) or `libproc`, whose header calls itself private.
public enum LoopbackPeer {
    /// The user id of the process that owns the socket `127.0.0.1:clientPort` connected to `127.0.0.1:serverPort`. Nil when
    /// the table can't be read or has no such entry (the caller then refuses the connection).
    /// The table's bytes. It may grow between asking its size and reading it: then (ENOMEM) once more with more room.
    static func table(read: (UnsafeMutableRawPointer?, UnsafeMutablePointer<Int>) -> Int32 = { sysctlbyname("net.inet.tcp.pcblist64", $0, $1, nil, 0) })
        -> (bytes: [UInt8], size: Int)? {
        var size = 0
        guard read(nil, &size) == 0, size > 0 else { return nil }
        for attempt in 0..<2 {
            size += size / (attempt == 0 ? 4 : 1) + 4096     // room for connections opened in between
            var buffer = [UInt8](repeating: 0, count: size)
            var length = size
            let result = buffer.withUnsafeMutableBytes { read($0.baseAddress, &length) }
            if result == 0 { return (buffer, length) }
            guard errno == ENOMEM else { return nil }
        }
        return nil
    }

    public static func uid(clientPort: UInt16, serverPort: UInt16) -> uid_t? {
        guard let (buffer, size) = table() else { return nil }
        let loopback = in_addr_t(0x7F00_0001).bigEndian
        return buffer.withUnsafeBytes { raw -> uid_t? in
            guard size >= MemoryLayout<xinpgen>.size else { return nil }
            // A header (`xinpgen`), the entries one after the other, each starting with its length, and a closing header.
            var offset = Int(raw.loadUnaligned(fromByteOffset: 0, as: UInt32.self))
            while offset + MemoryLayout<xtcpcb64>.size <= size {
                let length = Int(raw.loadUnaligned(fromByteOffset: offset, as: UInt32.self))
                guard length >= MemoryLayout<xtcpcb64>.size else { break }
                let entry = raw.loadUnaligned(fromByteOffset: offset, as: xtcpcb64.self)
                let pcb = entry.xt_inpcb
                // Only a connection that is up: a socket in TIME_WAIT or closing that reused the port is not the peer.
                if entry.t_state == TCPS_ESTABLISHED,
                   UInt16(bigEndian: pcb.inp_lport) == clientPort, UInt16(bigEndian: pcb.inp_fport) == serverPort,
                   pcb.inp_vflag & UInt8(INP_IPV4) != 0,
                   pcb.inp_dependladdr.inp46_local.ia46_addr4.s_addr == loopback,
                   pcb.inp_dependfaddr.inp46_foreign.ia46_addr4.s_addr == loopback {
                    return pcb.xi_socket.so_uid
                }
                offset += length
            }
            return nil
        }
    }
}
