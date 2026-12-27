// The only JS API boundary. Native code verifies the full assembled digest.
// No browser, DOM, network or Web Crypto is needed by this synchronous path.
(function (root, glyph) {
    'use strict';
    let packet, key;
    root.tmStart = function (bytes, digest) {
        if (!bytes.length || bytes.length > glyph.MAX || digest.length !== 16) throw Error('Invalid payload');
        packet = bytes;
        key = digest;
        return Math.ceil(bytes.length / glyph.capacity(3));
    };
    root.tmFrame = function (index) {
        return glyph.raster(glyph.optical(packet, 3, index, key), 4);
    };
    root.tmRead = function (data, width, height) {
        try {
            const f = glyph.readOptical({data, width, height});
            return {size:f.size, index:f.index, total:f.total, id:f.id,
                    depth:f.depth, capacity:glyph.capacity(f.depth), bytes:f.bytes};
        } catch (e) {
            return null;
        }
    };
})(this, this.CauliGlyph);
