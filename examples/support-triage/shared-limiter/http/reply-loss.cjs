const fs = require('node:fs');
const net = require('node:net');

const dir = process.argv[2];
const arm = `${dir}/drop-next`;
const marker = `${dir}/dropped`;
const hold = `${dir}/hold-next`;
const held = `${dir}/held`;
const accepted = 'HTTP/1.1 204 ';
let authority = `${dir}/authority.sock`;
let release;

process.once('SIGUSR2', () => {
    authority = `${dir}/authority-v2.sock`;
    release?.();
});

net.createServer(client => {
    const upstream = net.createConnection(authority);
    client.on('error', () => upstream.destroy());
    client.on('close', () => upstream.destroy());
    upstream.on('error', () => client.destroy());
    if (fs.existsSync(hold)) {
        fs.unlinkSync(hold);
        upstream.pipe(client);
        client.once('data', first => {
            // Hold the first bytes before admission, bound to the old authority connection.
            client.pause();
            release = () => {
                release = undefined;
                upstream.write(first);
                client.pipe(upstream);
            };
            fs.writeFileSync(held, 'request received\n', { flag: 'wx' });
        });
        return;
    }
    client.pipe(upstream);
    if (!fs.existsSync(arm)) {
        upstream.pipe(client);
        return;
    }

    fs.unlinkSync(arm);
    // This case has one outstanding request. Forward errors normally; only
    // suppress a confirmed admission so an outage cannot pass this test.
    let prefix = Buffer.alloc(0);
    upstream.on('end', () => client.end(prefix));
    upstream.on('data', function observe(bytes) {
        prefix = Buffer.concat([prefix, bytes]);
        if (prefix.length < accepted.length) return;
        upstream.removeListener('data', observe);
        if (prefix.subarray(0, accepted.length).toString('ascii') === accepted) {
            fs.writeFileSync(marker, 'accepted\n', { flag: 'wx' });
            client.destroy();
            upstream.destroy();
            return;
        }
        client.write(prefix);
        prefix = Buffer.alloc(0);
        upstream.pipe(client, { end: false });
    });
}).listen(`${dir}/replay.sock`);
