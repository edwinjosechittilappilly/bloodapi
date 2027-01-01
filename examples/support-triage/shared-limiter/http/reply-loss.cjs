const fs = require('node:fs');
const net = require('node:net');

const dir = process.argv[2];
const arm = `${dir}/drop-next`;
const marker = `${dir}/dropped`;
const accepted = 'HTTP/1.1 204 ';

net.createServer(client => {
    const upstream = net.createConnection(`${dir}/authority.sock`);
    client.on('error', () => upstream.destroy());
    client.on('close', () => upstream.destroy());
    upstream.on('error', () => client.destroy());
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
