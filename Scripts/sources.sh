core=Vendor/CauliCore
codec=(-ICodec -I"$core/src" -I"$core/adapters" Codec/Optics.c Codec/TMCodec.c Codec/Transfer.c "$core/adapters/transfermate.c"
       "$core/src/caulicore.c" "$core/src/adaptive.c" "$core/src/digest.c" -lz)
ios=(App/Volumes.m App/Scanner.m App/Glyph.m App/GlyphPlayer.m -weak_framework UniformTypeIdentifiers -framework JavaScriptCore
     -framework CoreVideo -framework CoreMedia)
