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
    // Keep the colour table in sync with the pinned library.
    root.tmPalette = function () {
        const grid = new Uint8Array(112*112), rgba = new Uint8Array(40);
        for (let i=0; i<10; i++) grid[i]=i;
        const line = glyph.raster(grid,2).data;
        for (let i=0; i<10; i++) rgba.set(line.subarray(i*8,i*8+4),i*4);
        return rgba;
    };
    root.tmGrid = function (index) {
        return glyph.optical(packet,3,order[index],key,true);
    };
    root.tmFrame = function (index) {
        return glyph.raster(root.tmGrid(index),4);
    };
    // Keep a bounded set of incomplete CC1 groups. A loop or manual
    // jump can supply missing frames without losing the earlier pass.
    const pending = new Map();
    root.tmSymbols = function (symbols) {
        if (!glyph.frameData || symbols.length!==8160) return null;
        let frame;
        try { frame=glyph.frameData(symbols,3); }
        catch (e) { return null; }
        return ingest(frame) || {ignored:true};
    };
    root.tmRead = function (data, width, height) {
        let f;
        try {
            f = glyph.readOptical({data, width, height});
        } catch (e) {
            return null;
        }
        return ingest(f);
    };
    function ingest(f) {
        if (f.size < 5 || f.size > glyph.MAX) return null;
        if (lastPart && f.parity && glyph.equal(lastPart,f.id)) return null;
        if (rx.first && !glyph.equal(rx.first.id,f.id) &&
            rx.first.size<=80*glyph.capacity(3) && f.size<=80*glyph.capacity(3)) {
            pending.set(rx.first.id.join(','),rx);
            const id=f.id.join(',');
            rx=pending.get(id) || new glyph.Assembly();
            pending.delete(id);
            if (pending.size>8) pending.delete(pending.keys().next().value);
        } else if (!rx.first && pending.size) {
            const id=f.id.join(',');
            rx=pending.get(id) || rx;
            pending.delete(id);
        }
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
