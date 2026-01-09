---
name: java-troubleshooter
description: Comprehensive Java backend troubleshooting for production issues in Kubernetes environments. Use when diagnosing: (1) Performance issues - high CPU, memory leaks, slow queries, GC problems; (2) Exceptions and errors - application crashes, NPEs, timeout errors, stack trace analysis; (3) Concurrency issues - deadlocks, thread pool exhaustion, race conditions; (4) Resource constraints - OOM, file descriptor limits, connection pool exhaustion. Provides workflows for JDK tools (jps, jstat, jmap, jstack, jinfo), K8s container diagnostics, log analysis (ELK/Loki), and metrics interpretation (Prometheus/Grafana). Trigger on keywords: "CPU high", "memory leak", "OOM", "slow", "timeout", "deadlock", "thread dump", "heap dump", "crash", "exception", "error", "production issue", "troubleshoot", "diagnose".
---

# Java Troubleshooter

Comprehensive diagnostic workflows for Java backend production issues in Kubernetes environments.

## Quick Start

Identify the problem type and follow the corresponding workflow:

| Symptom | Problem Type | Workflow |
|---------|-------------|----------|
| High CPU usage, slow response | Performance | [Performance Issues](#performance-issues) |
| OutOfMemoryError, gradual memory increase | Memory Leak | [Memory Issues](#memory-issues) |
| Application crash, uncaught exceptions | Exception | [Exception Analysis](#exception-analysis) |
| Deadlock, thread pool full | Concurrency | [Concurrency Issues](#concurrency-issues) |
| Database query slow | Slow Query | [Database Issues](#database-issues) |

## Pre-Diagnostic Checklist

Before diving into diagnostics, gather context:

1. **Timeframe**: When did the issue start? Exact timestamps?
2. **Scope**: Which services/pods are affected? All instances or specific ones?
3. **Changes**: Recent deployments, config changes, traffic spikes?
4. **Impact**: User-facing symptoms? Error rates? Latency increases?

## Performance Issues

### CPU High Workflow

1. **Identify the process**
   ```bash
   kubectl exec -it <pod-name> -- jps -l
   ```

2. **Check CPU usage by thread**
   ```bash
   kubectl exec -it <pod-name> -- top -H
   # Find thread IDs (PID column) consuming CPU
   # Convert PID to hex: printf '%x' <pid>
   ```

3. **Get thread dump**
   ```bash
   kubectl exec -it <pod-name> -- jstack <pid> > /tmp/thread_dump.txt
   # Search for nid=0x<hex-thread-id>
   ```

4. **Analyze hot methods** - See [JDK Tools Reference](references/jdk-tools.md)

### GC Overhead Workflow

1. **Check GC statistics**
   ```bash
   kubectl exec -it <pod-name> -- jstat -gcutil <pid> 1000 10
   ```

2. **Analyze GC logs** - Search for:
   - Full GC frequency and duration
   - GC cause (System.gc(), allocation failure, etc.)
   - Heap before/after GC

3. **Check Prometheus metrics**
   - `jvm_gc_pause_seconds`
   - `jvm_gc_pause_seconds_sum`
   - `jvm_memory_committed_bytes`

## Memory Issues

### Memory Leak Workflow

1. **Enable GC logging** if not already enabled (requires restart)
   ```
   -XX:+PrintGCDetails -XX:+PrintGCDateStamps
   ```

2. **Monitor heap trend**
   ```bash
   kubectl exec -it <pod-name> -- jstat -gc <pid> 5000 100
   # Watch Old Gen usage trending upward
   ```

3. **Capture heap dump**
   ```bash
   kubectl exec -it <pod-name> -- jmap -dump:format=b,file=/tmp/heap.hprof <pid>
   kubectl cp <pod-name>:/tmp/heap.hprof ./heap.hprof
   ```

4. **Analyze with MAT/jvisualvm** - Look for:
   - Dominator tree for largest objects
   - Leak suspects report
   - Duplicate strings/arrays

5. **Common leak patterns** - See [Memory Issues Guide](references/memory-issues.md)

### OutOfMemoryError Workflow

1. **Identify OOM type** from logs:
   - `java.lang.OutOfMemoryError: Java heap space` → Heap too small or leak
   - `java.lang.OutOfMemoryError: Metaspace` → Class loading issue
   - `java.lang.OutOfMemoryError: GC overhead limit exceeded` → 98% time in GC
   - `java.lang.OutOfMemoryError: Direct buffer memory` → Native memory issue

2. **Immediate actions**:
   - Check heap dump if automatically captured (`-XX:+HeapDumpOnOutOfMemoryError`)
   - Review recent code changes for new large object allocations
   - Check for caching without eviction policies

3. **Long-term fixes** - See [Memory Issues Guide](references/memory-issues.md)

## Exception Analysis

### Workflow

1. **Collect full stack traces** from ELK/Loki:
   ```bash
   # Query by exception type
   "java.lang.NullPointerException" AND service="<service-name>"
   ```

2. **Categorize exception**:
   - **NPE** - Missing null check, uninitialized field
   - **ClassNotFoundException** - Missing dependency, classpath issue
   - **NoSuchMethodError** - Version conflict, dependency mismatch
   - **TimeoutException** - Slow downstream service, deadlock
   - **ConnectionPoolException** - Pool exhaustion, connection leak

3. **Trace root cause**:
   - Start from bottom of stack trace (root cause)
   - Identify the triggering operation
   - Check surrounding code paths

4. **Check patterns in logs**:
   - Same exception occurring repeatedly?
   - Correlated with specific requests/users?
   - Started after a deployment?

### Common Exception Patterns

See [Exception Reference](references/exceptions.md) for detailed analysis of common exception types and their root causes.

## Concurrency Issues

### Deadlock Workflow

1. **Detect deadlock**
   ```bash
   kubectl exec -it <pod-name> -- jstack <pid> | grep -A 20 "Found one Java-level deadlock"
   ```

2. **Analyze deadlock** from thread dump:
   - Identify threads waiting on each other
   - Find the lock objects (monitor addresses)
   - Trace back to code locations

3. **Common deadlock patterns**:
   - Lock ordering inconsistency
   - Nested synchronized blocks
   - Waiting on external resources without timeout

### Thread Pool Exhaustion

1. **Check thread count**
   ```bash
   kubectl exec -it <pod-name> -- jstack <pid> | grep "java.lang.Thread.State" | sort | uniq -c
   ```

2. **Identify blocked state**
   - `BLOCKED` - Waiting for monitor lock
   - `WAITING` - Waiting indefinitely (Object.wait, LockSupport.park)
   - `TIMED_WAITING` - Waiting with timeout

3. **Check thread pool configurations**:
   - Tomcat: `maxThreads`
   - ExecutorService: corePoolSize, maximumPoolSize
   - Database: `maxConnections`

## Database Issues

### Slow Query Workflow

1. **Identify slow queries** from logs/metrics:
   ```
   query_time > 3000ms
   ```

2. **Check connection pool**:
   ```bash
   # From metrics
   hikaricp_connections_active / hikaricp_connections_max
   ```

3. **Analyze**:
   - Missing indexes?
   - N+1 queries?
   - Large result sets?
   - Lock contention?

## Kubernetes-Specific Diagnostics

### Pod-Level Commands

```bash
# Enter container
kubectl exec -it <pod-name> -- /bin/bash

# Check resource limits
kubectl describe pod <pod-name> | grep -A 5 "Limits"

# Check logs
kubectl logs <pod-name> --tail=1000 -f

# Check previous pod crash
kubectl logs <pod-name> --previous
```

### Resource Issues

1. **Check if throttled**:
   ```bash
   kubectl top pod <pod-name>
   # Compare with limits in pod spec
   ```

2. **Container killed by OOM**:
   ```bash
   kubectl describe pod <pod-name> | grep -A 5 "Last State"
   # Look for "OOMKilled"
   ```

## Log Analysis (ELK/Loki)

### Query Patterns

```bash
# Exception by type
"java.lang.NullPointerException" | stats count by stack_trace

# Errors over time
status:ERROR | stats count by time(1h)

# Correlate with latency
"timeout" AND latency > 5000

# Find all errors for specific request
request_id="<request-id>"
```

## Metrics Analysis (Prometheus/Grafana)

### Key Metrics to Monitor

| Metric | Alert Threshold |
|--------|----------------|
| `jvm_memory_used_bytes` / `jvm_memory_max_bytes` | > 80% |
| `jvm_gc_pause_seconds` | > 1s |
| `http_server_requests_seconds` | p95 > 3s |
| `hikaricp_connections_pending` | > 0 |
| `process_cpu_usage` | > 80% |

### Dashboard Queries

```promql
# Heap usage trend
jvm_memory_used_bytes{area="heap"} / jvm_memory_max_bytes{area="heap"}

# GC time per minute
rate(jvm_gc_pause_seconds_sum[1m])

# Request error rate
sum(rate(http_server_requests_seconds_count{status=~"5.."}[5m])) by (service)
```

## References

### Detailed Guides

- [JDK Tools Reference](references/jdk-tools.md) - Complete jps/jstat/jmap/jstack usage
- [Memory Issues Guide](references/memory-issues.md) - Memory leaks, OOM analysis
- [Exception Reference](references/exceptions.md) - Common exception patterns
- [Concurrency Issues Guide](references/concurrency.md) - Deadlocks, thread analysis

### Quick Scripts

See `scripts/` directory for executable diagnostic scripts:
- `k8s-diagnostics.sh` - K8s environment health check
- `thread-dump-analyzer.py` - Parse and analyze thread dumps
- `heap-summary.py` - Quick heap dump statistics
