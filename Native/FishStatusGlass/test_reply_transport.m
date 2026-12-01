// Real Unix-socket framing against a fixture router only. The test override
// validates a fixture peer; production always validates the Codex app/build.
#import <Cocoa/Cocoa.h>
static BOOL fixtureCompatible=YES;
#define FISH_REPLY_COMPATIBLE_PEER(fd) fixtureCompatible
#define FISH_APPEARANCE_PREFERENCES_DOMAIN @"local.desktop.cofish.fixture.reply-wire"
#define main OriginalTaskStackMain
#import "test_task_stack.m"
#undef main
int main(int argc,const char **argv){@autoreleasepool{
    if(argc<4)return 2;
    fixtureCompatible=argc<5||strcmp(argv[4],"unsupported")!=0;
    NSString *path=@(argv[1]),*host=@(argv[2]),*mode=@(argv[3]);
    NSError *error=nil;FishReplyConnection *connection=[FishReplyConnection new];
    BOOL ready=[connection prepare:path thread:@"00000000-0000-4000-8000-000000000001" host:host error:&error];
    NSDictionary *accepted=nil;
    if(ready&&![mode isEqual:@"probe"])accepted=[connection submit:@"fixture message" messageID:@"00000000-0000-4000-8000-000000000099" error:&error];
    NSDictionary *result=@{@"ready":@(ready),@"accepted":@(accepted!=nil),@"unknown":@(!accepted&&connection.mutationWritten),@"error":@(error.code)};
    puts([[NSString alloc]initWithData:[NSJSONSerialization dataWithJSONObject:result options:0 error:nil] encoding:NSUTF8StringEncoding].UTF8String);
    return 0;
}}
