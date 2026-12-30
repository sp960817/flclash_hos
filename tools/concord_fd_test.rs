// Included in concord-proxy's dgram::stream::tests by scripts/test-concord-fd.sh.
// Run alone: FD counts cover the entire test process.
#[tokio::test]
async fn closed_stream_socket_count() {
    use std::time::Duration;
    use tokio::net::TcpSocket;
    use tokio::time::{sleep, timeout};

    fn counts() -> (usize, usize) {
        let output = std::process::Command::new("lsof")
            .args(["-nP", "-Fft", "-p", &std::process::id().to_string()])
            .output()
            .unwrap();
        assert!(output.status.success());
        let lines = String::from_utf8(output.stdout).unwrap();
        let fds = lines
            .lines()
            .filter(|l| {
                l.strip_prefix('f')
                    .is_some_and(|v| v.parse::<u32>().is_ok())
            })
            .count();
        let sockets = lines
            .lines()
            .filter(|l| matches!(*l, "tIPv4" | "tIPv6" | "tunix"))
            .count();
        (fds, sockets)
    }

    let listener = TcpSocket::new_v4().unwrap();
    listener.set_recv_buffer_size(4096).unwrap();
    listener.bind("127.0.0.1:0".parse().unwrap()).unwrap();
    let listener = listener.listen(128).unwrap();
    let addr = listener.local_addr().unwrap();
    let tasks = crate::testing::test_tasks();
    let base = counts();
    assert!(base.1 >= 1);
    eprintln!("base FD/socket {base:?}");
    // Keep the remote halves alive to maintain a zero window through all rounds.
    let mut peers = Vec::new();
    let mut samples = Vec::new();
    for round in 1..=4 {
        for i in 0..32 {
            let sock = TcpSocket::new_v4().unwrap();
            sock.set_send_buffer_size(4096).unwrap();
            let client = sock.connect(addr).await.unwrap();
            let (mut peer, _) = listener.accept().await.unwrap();
            let session =
                StreamSession::new(Box::new(client), LenPrefix, LenPrefix, remote(), &tasks);
            if i % 4 == 0 {
                let mut pkt = PacketBuf::with_headroom(2);
                pkt.extend_from_slice(b"ok");
                send_packet(&session, &mut pkt, &remote()).await.unwrap();
                session.close();
                drop(session);
                let mut bytes = Vec::new();
                timeout(Duration::from_secs(2), peer.read_to_end(&mut bytes))
                    .await
                    .unwrap()
                    .unwrap();
                assert_eq!(bytes, b"\0\x02ok");
                continue;
            }
            // Darwin can grow the TCP buffers beyond the requested size.
            // Prove backpressure at the actual PacketSession send boundary.
            let mut blocked = false;
            for _ in 0..256 {
                let mut frame = PacketBuf::with_headroom(2);
                frame.extend_from_slice(&[1; 60000]);
                match timeout(
                    Duration::from_millis(25),
                    send_packet(&session, &mut frame, &remote()),
                )
                .await
                {
                    Ok(result) => result.unwrap(),
                    Err(_) => {
                        blocked = true;
                        break;
                    }
                }
            }
            assert!(blocked);
            if i % 2 == 1 {
                session.close();
            }
            drop(session);
            peers.push(peer);
        }
        sleep(Duration::from_secs(4)).await;
        let raw = counts();
        let client = (raw.0 - peers.len(), raw.1 - peers.len());
        eprintln!(
            "round {round} FD/socket raw {raw:?} peers {} adjusted {client:?}",
            peers.len()
        );
        samples.push(client);
    }
    let step = if std::env::var("FD_SAMPLE_MODE").as_deref() == Ok("baseline") {
        24
    } else {
        0
    };
    for (round, sample) in (1..=4).zip(samples) {
        assert_eq!(sample, (base.0 + step * round, base.1 + step * round));
    }
}

#[tokio::test(start_paused = true)]
async fn only_closed_writers_have_a_drain_deadline() {
    use std::time::Duration;
    use tokio::time::sleep;
    for resumes in [true, false] {
        let (state, parked, mut exited) = make_gate();
        let outbox = StreamOutbox::new(
            Box::new(GateWrite(state.clone())),
            (),
            &crate::testing::test_tasks(),
        );
        seed_and_park(&outbox, &parked).await;
        sleep(Duration::from_secs(60)).await;
        assert!(exited.try_recv().is_err());
        outbox.close();
        sleep(Duration::from_millis(200)).await;
        assert!(exited.try_recv().is_err());
        if resumes {
            let mut g = lock(&state);
            g.open = true;
            g.waker.take().unwrap().wake();
        }
        // Repeated close cannot extend the original deadline.
        sleep(Duration::from_millis(600)).await;
        outbox.close();
        sleep(Duration::from_millis(400)).await;
        exited.try_recv().unwrap();
        if resumes {
            assert_eq!(lock(&state).written, b"seed");
        } else {
            assert!(lock(&state).written.is_empty());
        }
    }
}
