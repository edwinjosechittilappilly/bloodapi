const fs = require('node:fs');
const net = require('node:net');

const dir = process.argv[2];
const arm = `${dir}/drop-next`;
const marker = `${dir}/dropped`;
const hold = `${dir}/hold-next`;
const held = `${dir}/held`;
const interrupted = `${dir}/hold-interrupted`;
const accepted = 'HTTP/1.1 204 ';
let authority = `${dir}/authority.sock`;
let release;

process.once('SIGUSR2', () => {
    authority = `${dir}/authority-v2.sock`;
    release?.();
});

function connect(client, target) {
    const upstream = net.createConnection(target);
    client.once('close', () => upstream.destroy());
    upstream.on('error', () => client.destroy());
    return upstream;
}

net.createServer(client => {
    client.on('error', () => client.destroy());
    const target = authority;
    if (fs.existsSync(hold)) {
        fs.unlinkSync(hold);
        let pending = true;
        client.once('close', () => {
            if (!pending) return;
            release = undefined;
            fs.writeFileSync(interrupted, 'replica closed before publication\n', { flag: 'wx' });
        });
        client.once('data', first => {
            // Bind to the old revision now, but open its socket only after publication.
            client.pause();
            release = () => {
                release = undefined;
                pending = false;
                const upstream = connect(client, target);
                upstream.write(first);
                client.pipe(upstream);
                upstream.pipe(client);
            };
            fs.writeFileSync(held, 'request received\n', { flag: 'wx' });
        });
        return;
    }
    const upstream = connect(client, target);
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
