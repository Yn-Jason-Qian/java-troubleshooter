# JDK Tools Reference

Complete reference for JDK diagnostic tools in production troubleshooting.

## Table of Contents

- [jps - Java Virtual Machine Process Status Tool](#jps)
- [jstat - JVM Statistics Monitoring Tool](#jstat)
- [jmap - Memory Map Tool](#jmap)
- [jstack - Stack Trace Tool](#jstack)
- [jinfo - Configuration Info Tool](#jinfo)

## jps

**Purpose**: List running Java processes on the target system.

### Basic Usage

```bash
# List all Java processes
jps

# List with full class name and arguments
jps -l

# List with arguments passed to main
jps -m

# List with full JVM arguments
jps -v

# Combined: show all details
jps -lvm
```

### K8s Usage

```bash
kubectl exec -it <pod-name> -- jps -lvm
```

### Common Output Columns

| Column | Description |
|--------|-------------|
| PID | Process ID |
| Main Class | Fully qualified class name |
| Args | Arguments passed to main() |
| JVM Args | Full JVM arguments including -X, -XX flags |

### Example Output

```
1234 org.apache.catalina.startup.Bootstrap -Xms2g -Xmx2g -XX:+UseG1GC
5678 com.example.ApplicationMain --profile=prod
```

## jstat

**Purpose**: Monitor JVM statistics including GC, class loading, JIT compilation.

### Syntax

```bash
jstat -<options> <pid> <interval> <count>
```

### GC Statistics (Most Common)

```bash
# GC utilization - single sample
jstat -gcutil <pid>

# GC utilization - every 1 second, 10 times
jstat -gcutil <pid> 1000 10

# Continuous monitoring
jstat -gcutil <pid> 5000
```

### Output Columns (gcutil)

| Column | Description |
|--------|-------------|
| S0 | Survivor 0 utilization % |
| S1 | Survivor 1 utilization % |
| E | Eden space utilization % |
| O | Old generation utilization % |
| M | Metaspace utilization % |
| CCS | Compressed class space utilization % |
| YGC | Young GC count |
| YGCT | Young GC total time (s) |
| FGC | Full GC count |
| FGCT | Full GC total time (s) |
| GCT | Total GC time (s) |

### Other jstat Options

```bash
# Detailed GC statistics
jstat -gc <pid> 1000 10

# New generation statistics
jstat -gcnew <pid> 1000 10

# Old generation statistics
jstat -gcold <pid> 1000 10

# Class loading statistics
jstat -class <pid> 1000 10

# JIT compilation statistics
jstat -compiler <pid> 1000 10
```

### Interpretation Guide

| Metric | Warning | Critical | Action |
|--------|---------|----------|--------|
| Old Gen % | > 70% | > 90% | Check for memory leak, consider heap increase |
| YGC rate | > 100/min | > 500/min | Tune Eden size, reduce object allocation |
| FGC rate | > 10/min | > 30/min | Major issue - check for memory leak |
| FGCT | > 1s | > 5s | Severe - investigate GC cause immediately |

## jmap

**Purpose**: Memory map tool for heap statistics, histogram, and heap dumps.

### ⚠️ Production Safety

- jmap causes **Full GC** when taking heap dumps
- Application may pause during dump (depends on heap size)
- Use during low-traffic periods when possible
- Ensure sufficient disk space for dump file

### Heap Statistics

```bash
# Heap summary (doesn't cause Full GC)
jmap -heap <pid>
```

**Output includes**:
- GC algorithm
- Heap configuration (min/max)
- Generation sizes and usage
- Survivor ratios

### Heap Dump

```bash
# Dump heap to file (causes Full GC)
jmap -dump:format=b,file=/tmp/heap.hprof <pid>

# Dump only live objects (more aggressive GC)
jmap -dump:live,format=b,file=/tmp/heap-live.hprof <pid>

# Compressed dump (requires jmap to support compression)
jmap -dump:format=b,file=/tmp/heap.hprof,compress=1 <pid>
```

### K8s Usage

```bash
# Dump on pod
kubectl exec -it <pod-name> -- jmap -dump:format=b,file=/tmp/heap.hprof <pid>

# Copy dump to local
kubectl cp <pod-name>:/tmp/heap.hprof ./heap.hprof

# Clean up remote dump to save space
kubectl exec -it <pod-name> -- rm /tmp/heap.hprof
```

### Heap Histogram

```bash
# Class histogram (counts instances per class)
jmap -histo:live <pid> | head -20

# Full histogram
jmap -histo <pid>
```

**Output interpretation**:
```
 num     #instances         #bytes  class name
   1:        84521       12048392  [C
   2:        42301        8460200  java.lang.String
   3:         5123        7234512  [B
```

Look for:
- Unexpectedly high instance counts
- Classes that shouldn't have many instances
- Growing counts between samples

### Cloning Tool Support

```bash
# Check if jmap is available (may be restricted)
jmap -help
```

**Alternative if jmap unavailable**:
- Use `-XX:+HeapDumpOnOutOfMemoryError` JVM flag
- Use `jcmd` instead: `jcmd <pid> GC.heap_dump /tmp/heap.hprof`

## jstack

**Purpose**: Print Java thread stack traces for debugging hangs, deadlocks, and performance issues.

### Basic Usage

```bash
# Print all thread stacks
jstack <pid>

# Print to file
jstack <pid> > /tmp/thread_dump.txt

# Lock jvm during dump (more consistent snapshot)
jstack -F <pid>
```

### K8s Usage

```bash
# Capture thread dump
kubectl exec -it <pod-name> -- jstack <pid> > thread_dump.txt

# Multiple dumps over time (compare for stuck threads)
for i in {1..5}; do
  kubectl exec -it <pod-name> -- jstack <pid> > td_$i.txt
  sleep 30
done
```

### Thread States

| State | Meaning | Action |
|-------|---------|--------|
| RUNNABLE | Executing or waiting for CPU | Check for CPU-intensive code |
| BLOCKED | Waiting to enter synchronized block | Find contended lock, reduce lock scope |
| WAITING | Waiting indefinitely (wait(), park()) | Check for missing notifications |
| TIMED_WAITING | Waiting with timeout | Usually normal, check if timeout too long |

### Deadlock Detection

```bash
# Detect deadlocks automatically
jstack <pid> | grep -A 20 "Found one Java-level deadlock"
```

**Deadlock output shows**:
- Threads involved
- Which locks each thread holds
- Which locks each thread is waiting for

### Thread Dump Analysis

**Key sections to examine**:

1. **"JNI global references"** - Native memory leaks
2. **"Java-level deadlock"** - Deadlocked threads
3. **Threads in BLOCKED state** - Lock contention
4. **Threads in WAITING state** - Check if should be RUNNABLE

**Analysis workflow**:
```bash
# Count threads by state
jstack <pid> | grep "java.lang.Thread.State" | sort | uniq -c

# Find threads by name
jstack <pid> | grep -A 50 "pool-1-thread-1"

# Find specific thread (convert PID to hex)
printf '%x\n' 12345  # Output: 3039
jstack <pid> | grep "nid=0x3039"
```

### Common Thread Patterns

| Pattern | Meaning | Example |
|---------|---------|---------|
| `http-nio-*` | Tomcat request threads | `http-nio-8080-exec-123` |
| `pool-*` | Custom thread pool | `pool-2-thread-5` |
| `Reference-*` | GC reference handlers | `Reference Handler` |
| `Finalizer` | Object finalization | `Finalizer` |

### jstack vs jcmd

```bash
# jcmd is the modern replacement
jcmd <pid> Thread.print

# With lock contention analysis
jcmd <pid> Thread.print -l
```

## jinfo

**Purpose**: Display and modify JVM configuration information.

### View Configuration

```bash
# View all JVM flags
jinfo -flags <pid>

# View system properties
jinfo -sysprops <pid>

# View specific flag
jinfo -flag UseG1GC <pid>

# View specific property
jinfo -sysprops <pid> | grep user.timezone
```

### Modify Configuration (Runtime)

⚠️ **Only works for manageable flags (marked as manageable in `java -XX:+PrintFlagsFinal`)**

```bash
# Enable flag
jinfo -flag +PrintGCDetails <pid>

# Disable flag
jinfo -flag -PrintGCDetails <pid>

# Set flag value
jinfo -flag MaxHeapFreeRatio=75 <pid>
```

### Common Use Cases

```bash
# Check GC algorithm
jinfo -flag UseG1GC <pid>
jinfo -flag UseParallelGC <pid>
jinfo -flag UseConcMarkSweepGC <pid>

# Check heap size settings
jinfo -flag InitialHeapSize <pid>
jinfo -flag MaxHeapSize <pid>

# Check GC logging
jinfo -flag PrintGC <pid>
jinfo -flag PrintGCDetails <pid>
```

## jcmd (Modern Alternative)

**Purpose**: Unified diagnostic tool (preferred over jmap/jstack in newer JDKs).

### Common Commands

```bash
# Get thread dump (replaces jstack)
jcmd <pid> Thread.print

# Get heap dump (replaces jmap)
jcmd <pid> GC.heap_dump /tmp/heap.hprof

# Get heap info (no dump, no GC)
jcmd <pid> GC.heap_info

# Get VM flags (replaces jinfo)
jcmd <pid> VM.flags

# Get system properties
jcmd <pid> VM.system_properties

# Get VM uptime
jcmd <pid> VM.uptime

# Get VM version
jcmd <pid> VM.version

# List all available commands
jcmd <pid> help
```

### Diagnostic Commands

```bash
# Class histogram
jcmd <pid> GC.class_histogram

# GC statistics
jcmd <pid> GC.get_stats

# Compiler statistics
jcmd <pid> Compiler.codecache
```

## Quick Reference Card

| Task | Command | Notes |
|------|---------|-------|
| Find Java PID | `jps -l` | or `ps aux \| grep java` |
| Check GC activity | `jstat -gcutil <pid> 1000` | Continuous monitoring |
| Heap summary | `jmap -heap <pid>` | No GC triggered |
| Thread dump | `jstack <pid>` | Safe, no pause |
| Heap dump | `jmap -dump:live,format=b,file=<path> <pid>` | Causes Full GC |
| Class histogram | `jmap -histo:live <pid> \| head -20` | Top 20 classes |
| Detect deadlock | `jstack <pid> \| grep -A 20 deadlock` | Auto-detects |
| Check GC algo | `jinfo -flag UseG1GC <pid>` | Check which GC |
| Thread count | `jstack <pid> \| grep -c "nid=0x"` | Total threads |
| Thread states | `jstack <pid> \| grep "State:" \| sort \| uniq -c` | Distribution |
