# Concurrency Issues Guide

Comprehensive guide for diagnosing and resolving Java concurrency problems in production.

## Table of Contents

- [Thread State Analysis](#thread-state-analysis)
- [Deadlock Detection and Resolution](#deadlock-detection-and-resolution)
- [Thread Pool Issues](#thread-pool-issues)
- [Lock Contention](#lock-contention)
- [Common Concurrency Bugs](#common-concurrency-bugs)

## Thread State Analysis

### Understanding Thread States

| State | Meaning | Common Causes |
|-------|---------|---------------|
| **RUNNABLE** | Executing on CPU or waiting for CPU | Normal execution, busy-wait loops |
| **BLOCKED** | Waiting to enter synchronized block | Lock contention, nested locks |
| **WAITING** | Waiting indefinitely (wait(), park(), join()) | Missing notify(), CountDownLatch |
| **TIMED_WAITING** | Waiting with timeout (sleep(), wait(n)) | Normal pauses, delays |

### Capturing Thread Dump

```bash
# Single snapshot
kubectl exec -it <pod> -- jstack <pid> > thread_dump.txt

# Multiple snapshots (compare for stuck threads)
for i in 1 2 3; do
  kubectl exec -it <pod> -- jstack <pid> > td_$i.txt
  sleep 30
done

# Continuous monitoring
watch -n 10 'kubectl exec -it <pod> -- jstack <pid> | grep "State:" | sort | uniq -c'
```

### Analyzing Thread Distribution

```bash
# Count threads by state
jstack <pid> | grep "java.lang.Thread.State" | sort | uniq -c

# Example output:
#    50 RUNNABLE
#    20 BLOCKED      ← Investigate!
#    30 WAITING
#   100 TIMED_WAITING
```

### Finding Specific Threads

```bash
# Find threads by name pattern
jstack <pid> | grep -A 50 "http-nio-8080-exec-1"

# Find thread by hex ID (convert PID to hex first)
printf '%x\n' 12345  # Output: 3039
jstack <pid> | grep "nid=0x3039"

# Find all blocked threads
jstack <pid> | grep -B 5 "BLOCKED"
```

### Thread Dump Structure

```
"pool-1-thread-5" #23 prio=5 os_prio=0 tid=0x00007f8a4c123000 nid=0x3039 waiting on condition [0x00007f8a34000000]
   java.lang.Thread.State: TIMED_WAITING (sleeping)
        at java.lang.Thread.sleep(Native Method)
        at com.example.Service.process(Service.java:125)
        - Locked <0x00000006f8a4e3d0> (a java.lang.Object)
   ...

Key fields:
- Thread name: "pool-1-thread-5"
- Thread ID: tid=0x... (Java thread ID)
- Native ID: nid=0x3039 (OS thread ID - matches top output)
- State: TIMED_WAITING
- Stack trace: Shows where thread is executing
- Locks: Shows held locks (- Locked) and waiting locks (- Waiting to lock)
```

## Deadlock Detection and Resolution

### Automatic Deadlock Detection

```bash
# Detect deadlocks
jstack <pid> | grep -A 100 "Found one Java-level deadlock"

# Or use jcmd
jcmd <pid> Thread.print | grep -A 100 "Found one Java-level deadlock"
```

### Understanding Deadlock Output

```
Found one Java-level deadlock:
============================
"Thread-1":
  waiting to lock monitor 0x00007f8a4c003000 (object 0x00000006f8a4e3d0, a java.lang.Object),
  which is held by "Thread-2"
"Thread-2":
  waiting to lock monitor 0x00007f8a4c004000 (object 0x00000006f8a4e3e0, a java.lang.Object),
  which is held by "Thread-1"

Java stack information for the threads listed above:
===================================================
"Thread-1":
        at com.example.Service.methodA(Service.java:50)
        - waiting to lock <0x00000006f8a4e3d0> (a java.lang.Object)
        - locked <0x00000006f8a4e3e0> (a java.lang.Object)
"Thread-2":
        at com.example.Service.methodB(Service.java:60)
        - waiting to lock <0x00000006f8a4e3e0> (a java.lang.Object)
        - locked <0x00000006f8a4e3d0> (a java.lang.Object)
```

### Common Deadlock Patterns

#### 1. Lock Ordering Inconsistency

```java
// BAD: Inconsistent lock order
public void transfer(Account from, Account to) {
    synchronized(from) {  // Thread 1: from=A, to=B
        synchronized(to) {  // Thread 2: from=B, to=A
            // Deadlock!
        }
    }
}

// GOOD: Consistent lock order
public void transfer(Account from, Account to) {
    Account first = from.id < to.id ? from : to;
    Account second = from.id < to.id ? to : from;
    synchronized(first) {
        synchronized(second) {
            // Safe - consistent ordering
        }
    }
}
```

#### 2. Nested Synchronized Methods

```java
// BAD: Callback holding lock
public class Service {
    public synchronized void process() {
        callback.onResult();  // Callback calls another synchronized method
    }
}

public class Callback {
    public synchronized void onResult() {
        service.process();  // Deadlock!
    }
}

// GOOD: Reduce lock scope
public void process() {
    synchronized(this) {
        // Only critical section
    }
    callback.onResult();  // Don't hold lock during callback
}
```

#### 3. Waiting Without Timeout

```java
// BAD: Indefinite wait
synchronized(lock) {
    while (!condition) {
        lock.wait();  // Could wait forever
    }
}

// GOOD: Wait with timeout
synchronized(lock) {
    long deadline = System.currentTimeMillis() + 5000;
    while (!condition) {
        long remaining = deadline - System.currentTimeMillis();
        if (remaining <= 0) {
            throw new TimeoutException("Condition not met");
        }
        lock.wait(remaining);
    }
}
```

### Deadlock Prevention

1. **Lock Ordering**: Always acquire locks in consistent global order
2. **Lock Timeout**: Use `tryLock(timeout)` instead of `lock()`
3. **Lock Scope**: Minimize time holding locks
4. **No Nested Locks**: Avoid acquiring multiple locks when possible
5. **Deadlock Detection**: Use `Lock` with `tryLock()` and timeout

```java
// GOOD: Using ReentrantLock with timeout
private final Lock lock1 = new ReentrantLock();
private final Lock lock2 = new ReentrantLock();

public void safeMethod() throws InterruptedException {
    while (true) {
        if (lock1.tryLock() && lock2.tryLock()) {
            try {
                // Critical section
                return;
            } finally {
                lock2.unlock();
                lock1.unlock();
            }
        }
        // Backoff
        Thread.sleep(100);
    }
}
```

## Thread Pool Issues

### Identifying Thread Pool Problems

```bash
# Check thread count growth
jstack <pid> | grep -c "pool-"

# Check thread states in pool
jstack <pid> | grep "pool-" | grep "State:" | sort | uniq -c

# Find stuck threads (same stack across multiple dumps)
diff td_1.txt td_2.txt | grep "pool-"
```

### Common Thread Pool Configurations

| Thread Pool | Default Config | Common Issues |
|-------------|----------------|---------------|
| **Tomcat** | maxThreads=200 | Too few: requests queued; Too many: memory/CPU pressure |
| **ExecutorService** | Cached: unbounded | May create too many threads under load |
| **ForkJoinPool** | parallelism=CPU cores | Recursive tasks causing stack overflow |
| **@Async (Spring)** | SimpleAsyncTaskExecutor | Creates new thread per task (no pooling!) |

### Thread Pool Exhaustion

**Symptoms**:
- Tasks rejected with `RejectedExecutionException`
- Application hangs or becomes very slow
- Thread count at maximum

**Diagnosis**:
```bash
# Check if threads are BLOCKED or WAITING
jstack <pid> | grep "pool-" | grep -E "(BLOCKED|WAITING)"

# Look for common patterns in stack traces
jstack <pid> | grep "pool-" | grep "java.net.SocketInputStream.socketRead0"
# → Waiting on slow downstream service
```

**Solutions**:

1. **Increase pool size** (if CPU-bound and not enough threads):
```java
ThreadPoolExecutor executor = new ThreadPoolExecutor(
    20,  // corePoolSize
    100, // maximumPoolSize
    60, TimeUnit.SECONDS,
    new LinkedBlockingQueue<>(1000),
    new ThreadPoolExecutor.CallerRunsPolicy()  // Don't reject
);
```

2. **Fix slow operations** (if threads stuck on I/O):
```java
// Add timeout to all I/O operations
RestTemplate restTemplate = new RestTemplateBuilder()
    .setConnectTimeout(Duration.ofSeconds(5))
    .setReadTimeout(Duration.ofSeconds(10))
    .build();
```

3. **Use appropriate queue**:
```java
// Bounded queue with rejection policy
new LinkedBlockingQueue<>(1000)  // Don't queue unbounded
```

4. **Monitor and alert**:
```java
@Configuration
public class ThreadPoolConfig {
    @Bean
    public ThreadPoolTaskExecutor executor() {
        ThreadPoolTaskExecutor executor = new ThreadPoolTaskExecutor();
        executor.setCorePoolSize(20);
        executor.setMaxPoolSize(100);
        executor.setQueueCapacity(1000);
        executor.setRejectedExecutionHandler(new ThreadPoolExecutor.CallerRunsPolicy());
        executor.setThreadNamePrefix("async-");
        executor.setTaskDecorator(runnable -> {
            // Metrics recording
            return () -> {
                long start = System.currentTimeMillis();
                try {
                    runnable.run();
                } finally {
                    long duration = System.currentTimeMillis() - start;
                    // Record metric
                }
            };
        });
        return executor;
    }
}
```

### Thread Pool Metrics to Monitor

| Metric | Meaning | Warning Threshold |
|--------|---------|-------------------|
| Active threads | Currently executing tasks | > 80% of maxPoolSize |
| Queue size | Tasks waiting to execute | Growing continuously |
| Completed tasks | Total tasks completed | N/A (trend) |
| Rejected tasks | Tasks rejected | > 0 (should be 0) |

## Lock Contention

### Detecting Lock Contention

```bash
# Find blocked threads
jstack <pid> | grep -B 10 "BLOCKED (on object monitor)"

# Count blocked threads
jstack <pid> | grep -c "BLOCKED"

# Find contended locks
jstack <pid> | grep "waiting to lock" | sort | uniq -c | sort -rn
```

### High Contention Indicators

- Many threads in BLOCKED state
- Same lock object appears frequently in "waiting to lock"
- Threads stuck on `synchronized` methods

### Reducing Lock Contention

#### 1. Reduce Lock Scope

```java
// BAD: Holding lock for entire method
public synchronized void processData() {
    validateInput();       // Doesn't need lock
    performCalculation();  // Doesn't need lock
    updateSharedState();   // Needs lock
    sendResponse();        // Doesn't need lock
}

// GOOD: Only lock critical section
public void processData() {
    validateInput();
    performCalculation();
    synchronized(this) {
        updateSharedState();  // Only this needs lock
    }
    sendResponse();
}
```

#### 2. Use Concurrent Collections

```java
// BAD: synchronized HashMap
private Map<String, Object> cache = Collections.synchronizedMap(new HashMap<>());

// GOOD: ConcurrentHashMap
private Map<String, Object> cache = new ConcurrentHashMap<>();

// BAD: synchronized ArrayList
private List<String> list = Collections.synchronizedList(new ArrayList<>());

// GOOD: CopyOnWriteArrayList (for reads-heavy)
private List<String> list = new CopyOnWriteArrayList<>();
```

#### 3. Use ReadWriteLock

```java
private final ReadWriteLock rwLock = new ReentrantReadWriteLock();

public String getData(String key) {
    rwLock.readLock().lock();  // Multiple readers allowed
    try {
        return cache.get(key);
    } finally {
        rwLock.readLock().unlock();
    }
}

public void updateData(String key, String value) {
    rwLock.writeLock().lock();  // Exclusive access
    try {
        cache.put(key, value);
    } finally {
        rwLock.writeLock().unlock();
    }
}
```

#### 4. Use Atomic Classes

```java
// BAD: synchronized counter
private int counter;
public synchronized int increment() {
    return counter++;
}

// GOOD: AtomicInteger
private AtomicInteger counter = new AtomicInteger(0);
public int increment() {
    return counter.incrementAndGet();
}
```

#### 5. Use Striped Locks

```java
// Instead of one global lock, use multiple locks by key
private final Map<Integer, Lock> locks = new ConcurrentHashMap<>();

private Lock getLockForKey(int key) {
    return locks.computeIfAbsent(key % 16, k -> new ReentrantLock());
}

public void process(int key) {
    Lock lock = getLockForKey(key);
    lock.lock();
    try {
        // Process key-specific data
    } finally {
        lock.unlock();
    }
}
```

## Common Concurrency Bugs

### Race Conditions

```java
// Classic check-then-act race condition
if (!map.containsKey(key)) {  // ← Check
    map.put(key, value);       // ← Act (race here!)
}

// FIX: Use atomic operation
map.putIfAbsent(key, value);

// Or compute
map.computeIfAbsent(key, k -> expensiveCreate());
```

### Visibility Issues

```java
// Problem: Thread may not see updated value
private volatile boolean running = true;  // volatile needed!

public void stop() {
    running = false;
}

public void run() {
    while (running) {  // Without volatile, loop may never exit
        // Do work
    }
}

// Or use AtomicBoolean for more complex operations
private AtomicBoolean running = new AtomicBoolean(true);
```

### Lost Wakeup Problem

```java
// BAD: Lost wakeup
synchronized(lock) {
    if (!condition) {
        lock.wait();  // May miss notify() that happened before wait
    }
}

// GOOD: Always use while loop
synchronized(lock) {
    while (!condition) {  // Guard against spurious wakeups
        lock.wait();
    }
}
```

### Double-Checked Locking

```java
// WRONG: Not thread-safe without volatile
private static Singleton instance;
public static Singleton getInstance() {
    if (instance == null) {  // First check
        synchronized(Singleton.class) {
            if (instance == null) {  // Second check
                instance = new Singleton();  // Problem: object may be partially constructed
            }
        }
    }
    return instance;
}

// CORRECT: Use volatile
private static volatile Singleton instance;
// OR: Use Initialization-on-demand holder idiom
private static class Holder {
    static final Singleton INSTANCE = new Singleton();
}
public static Singleton getInstance() {
    return Holder.INSTANCE;
}
```

### Thread Confinement Violation

```java
// Swing/Spring MVC: UI components/controllers must be accessed from single thread
// BAD: Updating UI from background thread
SwingUtilities.invokeLater(() -> label.setText(text));  // Correct for Swing

// For Spring MVC, use @Async correctly
@Async
public CompletableFuture<Result> asyncMethod() {
    // Don't update shared state without synchronization
    return CompletableFuture.completedFuture(result);
}
```

## Monitoring and Alerting

### Key Concurrency Metrics

```java
@Component
public class ConcurrencyMonitor {

    @Scheduled(fixedRate = 60000)
    public void monitorThreadPools() {
        Map<String, ThreadPoolExecutor> pools = getPools();
        for (Map.Entry<String, ThreadPoolExecutor> entry : pools.entrySet()) {
            ThreadPoolExecutor pool = entry.getValue();
            int active = pool.getActiveCount();
            int max = pool.getMaximumPoolSize();
            int queueSize = pool.getQueue().size();

            if (active > max * 0.8) {
                log.warn("Thread pool {} at {}% capacity", entry.getKey(), (active * 100 / max));
            }
            if (queueSize > 100) {
                log.warn("Thread pool {} queue size: {}", entry.getKey(), queueSize);
            }
        }
    }
}
```

### Thread Dump Automation

```bash
# Capture thread dump when CPU is high
if (( $(kubectl top pod <pod> --no-headers | awk '{print $2}' | sed 's/%//') > 80 )); then
    kubectl exec -it <pod> -- jstack $(kubectl exec <pod> -- jps | head -1) > cpu_high_$(date +%s).txt
fi
```

## Quick Diagnostic Commands

```bash
# Thread pool health check
kubectl exec -it <pod> -- bash -c '
  PID=$(jps | head -1)
  echo "=== Thread Count ==="
  jstack $PID | grep -c "nid=0x"
  echo "=== Thread States ==="
  jstack $PID | grep "State:" | sort | uniq -c
  echo "=== Blocked Threads ==="
  jstack $PID | grep "BLOCKED" | wc -l
  echo "=== Deadlock Check ==="
  jstack $PID | grep -c "Found one Java-level deadlock" || echo "No deadlock detected"
'
```

## Decision Tree

```
Threads not progressing?
├─ Are threads BLOCKED?
│  └─ Yes → Lock contention detected
│     ├─ Find contended lock: jstack | grep "waiting to lock"
│     └─ Reduce lock scope or use concurrent collections
├─ Are threads WAITING indefinitely?
│  └─ Yes → Missing notify or resource wait
│     └─ Check for: CountDownLatch, Future.get(), wait()
└─ Deadlock detected?
   └─ Yes → Immediate action required
      ├─ Capture thread dump
      ├─ Identify deadlocked threads and locks
      └─ Fix lock ordering or add timeouts
```
