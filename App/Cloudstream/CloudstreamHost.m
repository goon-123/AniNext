// Follows Cs3JvmHost of SkyStream (https://github.com/akashdh11/skystream) and of Cloudstream for iOS
// (https://github.com/senkuboy0-cyber/Cloudstream-for-ios), GPL-3.0. Changed for AniNext, 2027: the
// Java runtime is loaded when it is first used, and is not linked.

#import "CloudstreamHost.h"
#import "jni.h"
#import <dlfcn.h>

typedef jint (*CreateVM)(JavaVM **vm, void **env, void *arguments);
typedef void (^Completion)(NSString *answer);

// The runtime has no compiler on iOS and keeps Java's calls on the thread's own stack, which is far too
// small on the system's threads. Requests only pass through these two: the engine answers later.
static const NSUInteger stackSize = 8 * 1024 * 1024;
static const NSUInteger workerCount = 2;

static JavaVM *vm;
static jclass entry;
static jmethodID submitMethod;
static NSMutableDictionary<NSNumber *, Completion> *waiting;
static int64_t lastToken;

#pragma mark - Java's texts

// As UTF-16: what Java calls UTF-8 here is its own kind, which spoils emoji.
static jstring JavaText(JNIEnv *env, NSString *text) {
    NSUInteger length = text.length;
    unichar *characters = malloc(MAX(length, 1) * sizeof(unichar));
    [text getCharacters:characters range:NSMakeRange(0, length)];
    jstring result = (*env)->NewString(env, characters, (jsize)length);
    free(characters);
    return result;
}
static NSString *Text(JNIEnv *env, jstring text) {
    if (text == NULL) return nil;
    const jchar *characters = (*env)->GetStringChars(env, text, NULL);
    if (characters == NULL) return nil;
    NSString *result = [NSString stringWithCharacters:characters length:(NSUInteger)(*env)->GetStringLength(env, text)];
    (*env)->ReleaseStringChars(env, text, characters);
    return result;
}
/// What went wrong in the last call, or nil.
static NSString *Failure(JNIEnv *env) {
    jthrowable thrown = (*env)->ExceptionOccurred(env);
    if (thrown == NULL) return nil;
    (*env)->ExceptionClear(env);
    NSString *message = nil;
    jclass throwable = (*env)->FindClass(env, "java/lang/Throwable");
    if (throwable != NULL) {
        jmethodID describe = (*env)->GetMethodID(env, throwable, "toString", "()Ljava/lang/String;");
        jstring text = describe ? (jstring)(*env)->CallObjectMethod(env, thrown, describe) : NULL;
        if ((*env)->ExceptionCheck(env)) (*env)->ExceptionClear(env); else message = Text(env, text);
        if (text) (*env)->DeleteLocalRef(env, text);
        (*env)->DeleteLocalRef(env, throwable);
    }
    (*env)->ExceptionClear(env);
    (*env)->DeleteLocalRef(env, thrown);
    return message ?: @"Unknown Java exception";
}
static NSString *ErrorAnswer(NSString *type, NSString *message) {
    NSData *data = [NSJSONSerialization dataWithJSONObject:@{@"error": @{@"type": type, @"message": message ?: @""}} options:0 error:nil];
    return [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
}

#pragma mark - What the engine calls

static void JNICALL Emit(JNIEnv *env, jclass type, jstring event) {
    @autoreleasepool {
        NSString *text = Text(env, event);
        void (^handler)(NSString *) = CloudstreamHost.shared.onEvent;
        if (text && handler) handler(text);
    }
}
static void JNICALL Reply(JNIEnv *env, jclass type, jlong token, jstring answer) {
    @autoreleasepool {
        NSString *text = Text(env, answer);
        Completion completion = nil;
        @synchronized(waiting) {
            completion = waiting[@(token)];
            [waiting removeObjectForKey:@(token)];
        }
        if (completion) completion(text ?: ErrorAnswer(@"JavaException", @"Empty answer"));
    }
}

#pragma mark - Start

static NSString *RuntimePath(void) {
    return [NSBundle.mainBundle.privateFrameworksPath stringByAppendingPathComponent:@"OpenJDKRuntime.framework"];
}
static NSString *EnginePath(void) {
    return [NSBundle.mainBundle.bundlePath stringByAppendingPathComponent:@"CloudstreamEngine"];
}

/// On a thread with a large stack. Returns what went wrong, or nil.
static NSString *Start(NSString *folder) {
    NSString *runtime = RuntimePath();
    NSMutableArray<NSString *> *jars = [NSMutableArray array];
    for (NSString *name in [[NSFileManager.defaultManager contentsOfDirectoryAtPath:EnginePath() error:nil] sortedArrayUsingSelector:@selector(compare:)]) {
        if ([name hasSuffix:@".jar"]) [jars addObject:[EnginePath() stringByAppendingPathComponent:name]];
    }
    if (jars.count == 0) return @"This copy of AniNext has no engine in it.";
    // For everybody: the runtime looks for its own functions in the whole process.
    void *library = dlopen([runtime stringByAppendingPathComponent:@"OpenJDKRuntime"].fileSystemRepresentation, RTLD_NOW | RTLD_GLOBAL);
    if (library == NULL) {
        const char *reason = dlerror();
        return [NSString stringWithFormat:@"The Java runtime didn't load: %s", reason ?: "unknown"];
    }
    CreateVM create = (CreateVM)dlsym(library, "JNI_CreateJavaVM");
    if (create == NULL) return @"The Java runtime has no start function.";

    // It takes its class files from the framework's own "lib" folder; the two other modules are beside them.
    NSArray<NSString *> *texts = @[
        [@"-Djava.class.path=" stringByAppendingString:[jars componentsJoinedByString:@":"]],
        [NSString stringWithFormat:@"-Xbootclasspath/a:%@/lib/extras/java.logging.jar:%@/lib/extras/jdk.unsupported.jar", runtime, runtime],
        @"--add-exports=java.base/jdk.internal.access=ALL-UNNAMED",
        @"--add-exports=java.base/jdk.internal.misc=ALL-UNNAMED",
        @"--add-exports=java.base/jdk.internal.loader=ALL-UNNAMED",
        @"--add-exports=java.base/jdk.internal.logger=ALL-UNNAMED",
        @"--add-exports=java.base/jdk.internal.reflect=ALL-UNNAMED",
        @"--add-exports=java.base/sun.util.logging=ALL-UNNAMED",
        [@"-Djava.io.tmpdir=" stringByAppendingString:NSTemporaryDirectory()],
        [@"-Duser.home=" stringByAppendingString:folder],
        @"-Dfile.encoding=UTF-8", @"-Djava.awt.headless=true",
        @"-XX:+UseSerialGC", @"-Xss8m", @"-Xms64m", @"-Xmx512m",
    ];
    JavaVMOption *options = calloc(texts.count, sizeof(JavaVMOption));
    for (NSUInteger i = 0; i < texts.count; i++) options[i].optionString = strdup(texts[i].fileSystemRepresentation);
    JavaVMInitArgs arguments = {JNI_VERSION_1_8, (jint)texts.count, options, JNI_FALSE};
    JNIEnv *env = NULL;
    jint created = create(&vm, (void **)&env, &arguments);
    for (NSUInteger i = 0; i < texts.count; i++) free(options[i].optionString);
    free(options);
    if (created != JNI_OK) return [NSString stringWithFormat:@"The Java runtime didn't start (%d).", (int)created];

    jclass found = (*env)->FindClass(env, "dev/akash/cs3engine/jvm/EmbeddedEntry");
    if (found == NULL) return Failure(env) ?: @"The engine's first class is missing.";
    entry = (*env)->NewGlobalRef(env, found);
    jmethodID start = (*env)->GetStaticMethodID(env, entry, "start", "(Ljava/lang/String;Ljava/lang/String;)V");
    submitMethod = start ? (*env)->GetStaticMethodID(env, entry, "submit", "(JLjava/lang/String;)V") : NULL;
    if (submitMethod == NULL) return Failure(env) ?: @"The engine has other functions than expected.";
    JNINativeMethod natives[] = {
        {(char *)"emit", (char *)"(Ljava/lang/String;)V", (void *)Emit},
        {(char *)"reply", (char *)"(JLjava/lang/String;)V", (void *)Reply},
    };
    if ((*env)->RegisterNatives(env, entry, natives, 2) != JNI_OK) return Failure(env) ?: @"The engine didn't take AniNext's functions.";
    (*env)->CallStaticVoidMethod(env, entry, start, JavaText(env, folder), JavaText(env, @"ios"));
    return Failure(env);
}

#pragma mark - Host

@implementation CloudstreamHost {
    NSCondition *_condition;
    NSMutableArray<dispatch_block_t> *_jobs;
    BOOL _working;
    BOOL _started;
    NSString *_startFailure;
}

+ (CloudstreamHost *)shared {
    static CloudstreamHost *host;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        waiting = [NSMutableDictionary dictionary];
        host = [[CloudstreamHost alloc] init];
    });
    return host;
}
+ (BOOL)isBundled {
    return [NSFileManager.defaultManager fileExistsAtPath:[RuntimePath() stringByAppendingPathComponent:@"OpenJDKRuntime"]]
        && [NSFileManager.defaultManager fileExistsAtPath:[EnginePath() stringByAppendingPathComponent:@"engine-jvm.jar"]];
}
- (instancetype)init {
    if ((self = [super init])) { _condition = [[NSCondition alloc] init]; _jobs = [NSMutableArray array]; }
    return self;
}

- (void)send:(NSString *)request folder:(NSString *)folder completion:(Completion)completion {
    NSString *text = [request copy], *place = [folder copy];
    Completion finish = [completion copy];
    [_condition lock];
    if (!_working) {
        _working = YES;
        for (NSUInteger i = 0; i < workerCount; i++) {
            NSThread *thread = [[NSThread alloc] initWithTarget:self selector:@selector(work) object:nil];
            thread.stackSize = stackSize;
            thread.qualityOfService = NSQualityOfServiceUserInitiated;
            thread.name = [NSString stringWithFormat:@"cloudstream-%lu", (unsigned long)i];
            [thread start];
        }
    }
    [_jobs addObject:^{ [self pass:text folder:place completion:finish]; }];
    [_condition signal];
    [_condition unlock];
}
- (void)work {
    while (YES) {
        @autoreleasepool {
            [_condition lock];
            while (_jobs.count == 0) [_condition wait];
            dispatch_block_t job = _jobs.firstObject;
            [_jobs removeObjectAtIndex:0];
            [_condition unlock];
            job();
        }
    }
}
- (NSString *)startIn:(NSString *)folder {
    @synchronized(self) {
        if (!_started) { _started = YES; _startFailure = Start(folder); }
        return _startFailure;
    }
}
- (void)pass:(NSString *)request folder:(NSString *)folder completion:(Completion)completion {
    NSString *failure = [self startIn:folder];
    if (failure) { completion(ErrorAnswer(@"EngineStartError", failure)); return; }
    JNIEnv *env = NULL;
    if ((*vm)->GetEnv(vm, (void **)&env, JNI_VERSION_1_8) != JNI_OK && (*vm)->AttachCurrentThread(vm, (void **)&env, NULL) != JNI_OK) {
        completion(ErrorAnswer(@"EngineStartError", @"This thread could not join the Java runtime.")); return;
    }
    NSNumber *token;
    @synchronized(waiting) { token = @(++lastToken); waiting[token] = completion; }
    jstring text = JavaText(env, request);
    (*env)->CallStaticVoidMethod(env, entry, submitMethod, (jlong)token.longLongValue, text);
    if (text) (*env)->DeleteLocalRef(env, text);
    NSString *thrown = Failure(env);
    if (thrown == nil) return;
    // Unless the engine has answered it all the same.
    Completion left = nil;
    @synchronized(waiting) { left = waiting[token]; [waiting removeObjectForKey:token]; }
    if (left) left(ErrorAnswer(@"JavaException", thrown));
}

@end
