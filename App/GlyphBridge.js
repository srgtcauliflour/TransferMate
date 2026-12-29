// Synchronous boundary for JavaScriptCore. The native host checks the final
// payload digest with CommonCrypto before the app interprets any bytes.
(function (root, glyph) {
    'use strict';
    let packet, key, order, lastPart, rx = new glyph.Assembly();
    root.tmStart = function (bytes, digest) {
        if (!bytes.length || bytes.length > glyph.MAX || digest.length !== 16) throw Error('Invalid payload');
        packet = bytes;
        key = digest;
        const total = Math.ceil(bytes.length / glyph.capacity(3));
        order = [];
        // Play repairs immediately after each group, so the receiver does
        // not have to wait until the end of a long file to fill an early gap.
        for (let start=0; start<total; start+=80) {
            const limit = Math.min(start+80, total);
            for (let i=start;i<limit;i++) order.push(i);
            if (total>1) {
                for (let i=glyph.repairCount(start);i<glyph.repairCount(limit);i++)
                    order.push(total+i);
            }
        }
        return order.length;
    };
    root.tmFrame = function (index) {
        return glyph.raster(glyph.optical(packet, 3, order[index], key, true), 4);
    };
    root.tmRead = function (data, width, height) {
        let f;
        try {
            f = glyph.readOptical({data, width, height});
        } catch (e) {
            return null;
        }
        if (f.size < 5 || f.size > glyph.MAX) return null;
        // A TG2 part fits one CP1 group. Discard trailing repairs once
        // that part has completed, and let the next group start even if
        // the camera missed the end of the previous one.
        if (lastPart && f.parity && glyph.equal(lastPart,f.id)) return null;
        if (rx.first && !glyph.equal(rx.first.id,f.id) &&
            rx.first.size<=80*glyph.capacity(3) && f.size<=80*glyph.capacity(3))
            rx = new glyph.Assembly();
        try {
            rx.ingest(f);
        } catch (e) {
            return {conflict:true};
        }
        const status = {total:f.total, received:rx.parts.size, recovered:rx.recovered,
                        id:f.id, size:f.size};
        if (rx.parts.size === f.total) {
            const bytes = new Uint8Array(f.size);
            const cap = glyph.capacity(f.depth);
            for (const [i,piece] of rx.parts) bytes.set(piece,i*cap);
            status.bytes = bytes;
            if (bytes[0]===84 && bytes[1]===71 && bytes[2]===50) lastPart=f.id;
            rx = new glyph.Assembly();
        }
        return status;
    };
})(this, this.CauliGlyph);
