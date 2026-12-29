#import "Volumes.h"
#import <unistd.h>

@implementation Volumes {
    TGPlan _plan;
    NSMutableData *_flags;
    uint32_t _saved, _missing;
}
+ (NSURL *)directory {
    NSURL *base = [NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory
                                                    inDomains:NSUserDomainMask].firstObject;
    return [base URLByAppendingPathComponent:@"IncomingTG2" isDirectory:YES];
}
+ (void)discard {
    [NSFileManager.defaultManager removeItemAtURL:self.directory error:nil];
}
- (NSURL *)codeURL { return [Volumes.directory URLByAppendingPathComponent:@"received.txt"]; }
- (NSURL *)record { return [Volumes.directory URLByAppendingPathComponent:@"progress"]; }
- (uint32_t)total { return _plan.parts; }
- (uint32_t)saved { return _saved; }
- (uint32_t)missing { return _missing; }
- (BOOL)complete { return self.total && _saved==self.total; }
- (NSString *)summary {
    if (self.complete) return @"All parts saved";
    return [NSString stringWithFormat:@"%u of %u parts saved · Next needed %u",_saved,self.total,_missing+1];
}
- (instancetype)init {
    if (!(self=[super init])) return nil;
    // The first received packet is the manifest. Retain it so the exact
    // wire parser validates the saved metadata on each launch.
    NSURL *manifest = [Volumes.directory URLByAppendingPathComponent:@"manifest"];
    NSData *packet = [NSData dataWithContentsOfURL:manifest];
    TGPlan plan;
    uint32_t index;
    if (!packet || tg_parse(packet.bytes,packet.length,&plan,&index)!=TM_OK) return self;
    NSMutableData *flags = [NSMutableData dataWithContentsOfURL:self.record];
    if (flags.length!=plan.parts || ![NSFileManager.defaultManager fileExistsAtPath:self.codeURL.path]) return self;
    _plan=plan;
    _flags=flags;
    const uint8_t *bytes=flags.bytes;
    for (uint32_t i=0;i<plan.parts;i++) {
        if (bytes[i]==1) _saved++;
        if (i==_missing && bytes[i]==1) _missing++;
    }
    return self;
}
- (BOOL)begin:(NSData *)packet plan:(TGPlan)plan {
    NSFileManager *fm=NSFileManager.defaultManager;
    NSURL *dir=Volumes.directory;
    NSDictionary *attrs=@{NSFileProtectionKey:NSFileProtectionComplete};
    if (![fm createDirectoryAtURL:dir withIntermediateDirectories:YES attributes:attrs error:nil] ||
        ![dir setResourceValue:@YES forKey:NSURLIsExcludedFromBackupKey error:nil]) return NO;
    NSDictionary *storage=[fm attributesOfFileSystemForPath:dir.path error:nil];
    if ([storage[NSFileSystemFreeSize] unsignedLongLongValue]<tg_text_length(&plan)+(16u<<20)) return NO;
    NSMutableData *flags=[NSMutableData dataWithLength:plan.parts];
    NSURL *manifest=[dir URLByAppendingPathComponent:@"manifest"];
    NSDataWritingOptions options=NSDataWritingAtomic|NSDataWritingFileProtectionComplete;
    if (![[NSData data] writeToURL:self.codeURL options:options error:nil] ||
        ![flags writeToURL:self.record options:options error:nil] ||
        ![packet writeToURL:manifest options:options error:nil]) return NO;
    _plan=plan;
    _flags=flags;
    return YES;
}
- (NSString *)accept:(NSData *)packet {
    TGPlan plan;
    uint32_t index;
    if (tg_parse(packet.bytes,packet.length,&plan,&index)!=TM_OK) return @"Invalid part. Scan again.";
    NSString *failed=@"Couldn’t save this part. Check free space and scan again.";
    if (!self.total && ![self begin:packet plan:plan]) return failed;
    if (plan.bytes!=_plan.bytes || plan.mode!=_plan.mode || memcmp(plan.digits,_plan.digits,16) ||
        memcmp(plan.digest,_plan.digest,32)) return @"Different transfer. Resume the original or discard it first.";
    uint8_t *flags=_flags.mutableBytes;
    if (flags[index]==1) return nil;
    FILE *code=fopen(self.codeURL.fileSystemRepresentation,"r+b");
    if (!code) return failed;
    // Persist the data before marking a part received. Interrupted writes
    // can be replayed at the same offset without losing any other parts.
    BOOL ok=tg_write(code,&_plan,packet.bytes,packet.length)==TM_OK && !fsync(fileno(code));
    if (fclose(code) || !ok) return failed;
    FILE *record=fopen(self.record.fileSystemRepresentation,"r+b");
    if (!record) return failed;
    ok=!fseeko(record,index,SEEK_SET) && fputc(1,record)!=EOF && !fflush(record) && !fsync(fileno(record));
    if (fclose(record) || !ok) return failed;
    flags[index]=1;
    _saved++;
    while (_missing<self.total && flags[_missing]==1) _missing++;
    return nil;
}
- (TMStatus)verify:(FILE *)file progress:(TMProgress)tick context:(void *)context {
    return self.complete ? tg_verify(file,&_plan,tick,context) : TM_INVALID;
}
@end
