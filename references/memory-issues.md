# Memory Issues Guide

Comprehensive guide for diagnosing and resolving Java memory problems in production.

## Table of Contents

- [OutOfMemoryError Types](#outofmemoryerror-types)
- [Memory Leak Detection](#memory-leak-detection)
- [Common Memory Leak Patterns](#common-memory-leak-patterns)
- [Heap Dump Analysis](#heap-dump-analysis)
- [GC Tuning](#gc-tuning)

## OutOfMemoryError Types

### 1. Java Heap Space OOM

```
java.lang.OutOfMemoryError: Java heap space
```

**Causes**:
- Heap size too small for workload
- Memory leak (objects not garbage collected)
- Large temporary allocations
- Caching without eviction

**Diagnosis**:
```bash
# Check heap usage
jstat -gcutil <pid> 1000 10

# If Old Gen at 100% + Full GC not freeing memory → Likely leak
# If Eden/Old filling rapidly with normal object lifecycle → Size too small
```

**Immediate Actions**:
1. Capture heap dump if available
2. Check application logs for memory-intensive operations
3. Review heap size configuration vs available memory

**Long-term Solutions**:
- Increase heap: `-Xmx4g` (ensure physical memory available)
- Fix memory leak (see patterns below)
- Implement cache eviction policies
- Profile and optimize large object allocations

### 2. Metaspace OOM

```
java.lang.OutOfMemoryError: Metaspace
```

**Causes**:
- Class loading leak (dynamic class generation)
- Too many classes loaded
- Insufficient Metaspace size

**Common in**:
- Applications using reflection heavily
- Frameworks generating proxy classes (Hibernate, Spring AOP)
- Script engines (Groovy, JRuby)
- Hot reload in development

**Diagnosis**:
```bash
# Check Metaspace usage
jstat -gc <pid> 1000 | awk '{print $10}'  # MC column - Metaspace capacity

# Or with jmap
jmap -heap <pid> | grep -A 5 Metaspace
```

**Solutions**:
```bash
# Increase Metaspace
-XX:MaxMetaspaceSize=512m

# Enable class unloading (default in G1GC)
-XX:+ClassUnloadingWithConcurrentMark

# For class leaks: identify class loader leak using heap dump
```

### 3. GC Overhead Limit Exceeded

```
java.lang.OutOfMemoryError: GC overhead limit exceeded
```

**Meaning**: Application spending >98% of time in GC while recovering <2% of heap

**Causes**:
- Severe memory leak
- Heap way too small for workload
- Object allocation rate far exceeding GC capacity

**Immediate Actions**:
- Treat as memory leak - investigate immediately
- Consider emergency heap increase
- Check for accidental object creation in loops

### 4. Direct Buffer Memory

```
java.lang.OutOfMemoryError: Direct buffer memory
```

**Causes**:
- NIO direct byte buffers not released
- Native memory allocation exceeding limits
- Netty/other NIO frameworks using direct buffers

**Solutions**:
```bash
# Increase direct memory limit
-XX:MaxDirectMemorySize=1g

# Use system property to track leaks
-Dio.netty.leakDetection.level=paranoid  # For Netty
```

### 5. Unable to Create New Native Thread

```
java.lang.OutOfMemoryError: unable to create new native thread
```

**Causes**:
- Too many threads created
- OS thread limit reached
- Thread leak (threads not terminated)

**Diagnosis**:
```bash
# Count threads
jstack <pid> | grep -c "nid=0x"

# Check OS limits
ulimit -u  # Max user processes
```

**Solutions**:
- Fix thread leak (find thread creation without termination)
- Increase OS thread limit: `ulimit -u 4096`
- Use thread pools instead of creating threads

## Memory Leak Detection

### Step 1: Confirm Leak vs Size Issue

Monitor Old Generation usage over time:

```bash
# Watch Old Gen trending upward
jstat -gc <pid> 5000 100 | awk '{print $4, $6}'  # O and O columns (Old usage/capacity)
```

**Leak indicators**:
- Old Gen usage increases consistently over time
- Full GC doesn't free significant memory
- Usage pattern continues even after traffic reduction

**Not a leak**:
- Usage stabilizes at a steady level
- Full GC reduces usage significantly
- Usage correlates with traffic/load

### Step 2: Capture Heap Dump

```bash
# Trigger heap dump (causes Full GC)
jmap -dump:live,format=b,file=/tmp/heap.hprof <pid>

# Or configure automatic dump on OOM (no performance impact until OOM)
-XX:+HeapDumpOnOutOfMemoryError -XX:HeapDumpPath=/tmp/
```

### Step 3: Analyze with MAT/jvisualcmd

**Using Eclipse MAT (Memory Analyzer Tool)**:

1. Open heap.hprof in MAT
2. Run "Leak Suspects Report"
3. Examine "Dominator Tree"

**Key analysis steps**:

```bash
# Find largest objects
# In MAT: Dominator Tree → Sort by Retained Heap

# Find duplicate strings
# In MAT: Java Basics → String Duplicates

# Find classloader leaks
# In MAT: Java Basics → Class Loader Explorer
```

## Common Memory Leak Patterns

### 1. Static Collection Growth

**Pattern**:
```java
// BAD: Unbounded static collection
public class Cache {
    private static final Map<String, Object> CACHE = new HashMap<>();

    public void addToCache(String key, Object value) {
        CACHE.put(key, value);  // Never removed!
    }
}
```

**Fix**: Use `ConcurrentHashMap` with size limits or Caffeine/Guava cache:
```java
Cache<String, Object> cache = Caffeine.newBuilder()
    .maximumSize(10_000)
    .expireAfterWrite(10, TimeUnit.MINUTES)
    .build();
```

### 2. ThreadLocal Leak

**Pattern**:
```java
// BAD: ThreadLocal not cleaned up
public class MyClass {
    private static final ThreadLocal<LargeObject> threadLocal = new ThreadLocal<>();

    public void process() {
        threadLocal.set(new LargeObject());
        // Never call threadLocal.remove()
    }
}
```

**Issue**: In thread pools, threads are reused but ThreadLocal values accumulate

**Fix**: Always clean up in finally block:
```java
try {
    threadLocal.set(new LargeObject());
    // ... work ...
} finally {
    threadLocal.remove();  // Essential!
}
```

### 3. Listener Callback Leak

**Pattern**:
```java
// BAD: Listeners added but never removed
public class EventPublisher {
    private final List<EventListener> listeners = new ArrayList<>();

    public void addListener(EventListener listener) {
        listeners.add(listener);
    }
}
```

**Issue**: Short-lived objects register as listeners but are never unregistered

**Fix**: Use `WeakReference` for listeners or explicit unregistration:
```java
private final List<WeakReference<EventListener>> listeners = new ArrayList<>();
```

### 4. String Intern Leak

**Pattern**:
```java
// BAD: Excessive interning
string.intern();  // Stored in permgen/metaspace forever
```

**Issue**: Interned strings live in Metaspace forever

**Fix**: Only intern strings with limited, known values (e.g., enums)

### 5. Database Connection Leak

**Pattern**:
```java
// BAD: Connection not closed
Connection conn = dataSource.getConnection();
// ... use connection ...
// Forgot: conn.close();
```

**Fix**: Always use try-with-resources:
```java
try (Connection conn = dataSource.getConnection()) {
    // ... use connection ...
}  // Automatically closed
```

### 6. BufferedReader Not Closed

**Pattern**:
```java
// BAD: Reader not closed
BufferedReader reader = new BufferedReader(new FileReader(file));
// ... use reader ...
```

**Issue**: File handles and buffers accumulate

**Fix**: Use try-with-resources

### 7. unclosed I/O Streams

Any stream (InputStream, OutputStream, Reader, Writer) not closed leaks resources.

**Detection in heap dump**:
- Look for `java.io.FileInputStream`, `java.io.FileOutputStream`
- Many instances with large retained heap
- Associated with file descriptors or socket buffers

### 8. Cache Without Eviction

**Pattern**:
```java
// BAD: Cache grows unbounded
private Map<String, User> userCache = new HashMap<>();
```

**Fix**: Use proper caching library:
```java
private LoadingCache<String, User> userCache = Caffeine.newBuilder()
    .maximumSize(10_000)
    .expireAfterAccess(1, TimeUnit.HOURS)
    .build(this::loadUser);
```

### 9. Generational Data Accumulation

**Pattern**: Data structures that only grow, never shrink
- Lists that append but never remove
- Queues that fill but consumers can't keep up
- Accumulators without reset logic

**Detection**: Heap dump shows single large collection

**Fix**: Implement size limits, periodic cleanup, or bounded collections

### 10. ClassLoader Leak

**Pattern**: Common in web apps and frameworks using hot reload

**Symptoms**:
- Metaspace OOM
- Many instances of same class
- Multiple ClassLoaders for same classes

**Causes**:
- ThreadLocal with thread from parent ClassLoader
- Static references to classes from child ClassLoader
- JDBC drivers not deregistered

**Detection in heap dump**:
- "Class Loader Explorer" in MAT
- Look for multiple ClassLoaders with loaded classes
- Search for "ClassLoader" references

## Heap Dump Analysis

### Quick Heap Size Summary

```bash
# Get heap info without dump
jmap -heap <pid>

# Or use jcmd (modern)
jcmd <pid> GC.heap_info
```

### Class Histogram Analysis

```bash
# Get top classes by instance count
jmap -histo:live <pid> | head -30

# Example output analysis:
# 500000: 5000000 bytes: char[]          → String data
# 300000: 9000000 bytes: java.lang.String → String objects
# 100000: 2000000 bytes: byte[]          → Likely cached data
```

**What to look for**:
- Classes with unexpectedly high instance counts
- Growth between repeated histograms
- Custom domain objects (com.yourcompany.*) near top

### MAT (Memory Analyzer Tool) Workflow

1. **Open Heap File**
   - File → Open Heap Dump
   - Wait for indexing (can take time for large dumps)

2. **Leak Suspects Report**
   - Automatically runs on open
   - Shows suspected leak objects
   - Check "Problem Suspect 1", "Problem Suspect 2"

3. **Dominator Tree**
   - Lists objects by retained heap size
   - "Retained Heap" = total memory held by object + all references
   - Expand largest objects to find what they hold

4. **Path to GC Roots**
   - Right-click object → "Path to GC Roots"
   - Shows chain of references keeping object alive
   - Find who's holding the reference

5. **Duplicate Strings**
   - Java Basics → String Duplicates
   - Find repeated string values that could be interned
   - Often shows JSON keys, repeated values in lists

### Common Heap Dump Findings

| Finding | Meaning | Action |
|---------|---------|--------|
| Large `HashMap`/`ArrayList` | Unbounded collection | Find owner, add size limit |
| Many `byte[]` | Likely cached data | Implement cache eviction |
| Duplicate strings | Repeated values | Consider interning or deduplication |
| `char[]` with same prefix | String concatenation in loops | Use `StringBuilder` |
| Many `Thread` objects | Thread leak | Find thread creation without termination |
| Many `Connection` objects | Resource leak | Ensure all connections closed |
| Multiple ClassLoaders | ClassLoader leak | Check ThreadLocal cleanup |

## GC Tuning

### Selecting GC Algorithm

| GC | Use Case | Flags |
|----|----------|-------|
| **Serial** | Small heaps, single CPU | `-XX:+UseSerialGC` |
| **Parallel** | Throughput focus, multi-CPU | `-XX:+UseParallelGC` |
| **G1** | Large heaps, low pause (default in Java 9+) | `-XX:+UseG1GC` |
| **ZGC** | Very large heaps, ultra-low pause | `-XX:+UseZGC` (Java 15+) |
| **Shenandoah** | Similar to ZGC | `-XX:+UseShenandoahGC` |

### G1GC Tuning (Most Common)

```bash
# Target max pause time (default 200ms)
-XX:MaxGCPauseTimeMillis=200

# Set region size (default based on heap)
-XX:G1HeapRegionSize=16m

# For concurrent cycle completion issues
-XX:InitiatingHeapOccupancyPercent=45  # Default 45

# For OOM in allocation failure
-XX:G1ReservePercent=10  # Default 10
```

### Common GC Issues

| Issue | Symptom | Fix |
|-------|---------|-----|
| **GC Thrashing** | Continuous GC, little progress | Increase heap, reduce allocation |
| **Allocation Failure** | `to-space exhausted` | Increase heap, tune G1 |
| **Mixed GC Too Long** | Long pauses | Decrease `-XX:G1MixedGCCountTarget` |
| **Full GC Frequent** | Many full GCs | Check for memory leak |

### GC Logging for Analysis

```bash
# Java 8
-XX:+PrintGCDetails -XX:+PrintGCDateStamps -Xloggc:/tmp/gc.log

# Java 9+ (unified logging)
-Xlog:gc*:file=/tmp/gc.log:time,uptime:filecount=5,filesize=10m

# Include class histogram after Full GC
-XX:+HeapDumpBeforeFullGC -XX:+HeapDumpAfterFullGC
```

### Analyzing GC Logs

Using **GCViewer** or **GCLogViewer**:
- Look for Full GC frequency
- Check if heap usage increases over time (leak)
- Identify longest GC pauses
- Correlate GC with application events

**Manual analysis**:
```bash
# Count GC types
grep "Full GC" gc.log | wc -l
grep "GC pause" gc.log | wc -l

# Find longest pauses
grep "GC pause" gc.log | awk '{print $3}' | sort -n | tail -10

# Check heap trend
grep "heap" gc.log | awk '{print $NF}' | tail -20
```

## Quick Diagnostic Commands

```bash
# Memory health check in one command
kubectl exec -it <pod> -- bash -c "
  echo '=== Heap Usage ==='
  jstat -gcutil \$(jps | head -1) 1000 5
  echo '=== Top 10 Classes ==='
  jmap -histo:live \$(jps | head -1) | head -12
  echo '=== JVM Flags ==='
  jinfo -flags \$(jps | head -1) | grep -E 'HeapSize|Metaspace'
"
```

## Decision Tree

```
Is Old Gen at 100%?
├─ Yes
│  └─ Does Full GC free memory?
│     ├─ Yes → Not a leak, consider heap increase or GC tuning
│     └─ No → Memory leak! Capture heap dump, analyze
└─ No (<100% but high)
   └─ Is usage consistently increasing over time?
      ├─ Yes → Memory leak starting, capture dump
      └─ No → Normal operation, monitor
```
