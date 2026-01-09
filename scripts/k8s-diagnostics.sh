#!/bin/bash
# Kubernetes Java Pod Diagnostics Script
# Usage: ./k8s-diagnostics.sh <namespace> <pod-name> [container-name]

set -e

# Color output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

# Check arguments
if [ $# -lt 2 ]; then
    echo "Usage: $0 <namespace> <pod-name> [container-name]"
    echo "Example: $0 default my-app-12345 my-app"
    exit 1
fi

NAMESPACE=$1
POD_NAME=$2
CONTAINER_NAME=${3:-$(kubectl get pod "$POD_NAME" -n "$NAMESPACE" -o jsonpath='{.spec.containers[0].name}')}

echo -e "${BLUE}=== Kubernetes Java Pod Diagnostics ===${NC}"
echo "Namespace: $NAMESPACE"
echo "Pod: $POD_NAME"
echo "Container: $CONTAINER_NAME"
echo ""

# Function to run command in pod
kexec() {
    kubectl exec -n "$NAMESPACE" "$POD_NAME" -c "$CONTAINER_NAME" -- "$@"
}

# Function to check if Java is installed
check_java() {
    echo -e "${BLUE}=== Checking Java Installation ===${NC}"
    if kexec which java >/dev/null 2>&1; then
        kexec java -version
        echo ""
    else
        echo -e "${RED}Java not found in container${NC}"
        exit 1
    fi
}

# Get Java PID
get_java_pid() {
    kexec jps | head -1 | awk '{print $1}'
}

# 1. Pod Status Check
echo -e "${BLUE}=== 1. Pod Status ===${NC}"
kubectl get pod "$POD_NAME" -n "$NAMESPACE"
echo ""

# 2. Resource Usage
echo -e "${BLUE}=== 2. Resource Usage ===${NC}"
echo "CPU/Memory Usage:"
kubectl top pod "$POD_NAME" -n "$NAMESPACE" 2>/dev/null || echo "Metrics server not available"
echo ""

echo "Resource Limits:"
kubectl describe pod "$POD_NAME" -n "$NAMESPACE" | grep -A 3 "Limits\|Requests" || echo "No limits set"
echo ""

# 3. Recent Logs
echo -e "${BLUE}=== 3. Recent Logs (Last 50 lines) ===${NC}"
kubectl logs "$POD_NAME" -n "$NAMESPACE" --tail=50 --container="$CONTAINER_NAME"
echo ""

# 4. Check Java
check_java

# 5. Java Process Info
echo -e "${BLUE}=== 4. Java Process Information ===${NC}"
JAVA_PID=$(get_java_pid)
echo "Java PID: $JAVA_PID"
echo ""

# 6. JVM Flags
echo -e "${BLUE}=== 5. JVM Configuration ===${NC}"
echo "Heap Size:"
kexec jinfo -flag "$JAVA_PID" | grep -E "HeapSize|MaxHeapSize|InitialHeapSize" || echo "Cannot get heap info"
echo ""

echo "GC Algorithm:"
kexec jinfo -flag "$JAVA_PID" | grep -E "UseGC|UseParallelGC|UseG1GC|UseZGC" || echo "Cannot get GC info"
echo ""

# 7. Heap Usage
echo -e "${BLUE}=== 6. Heap Usage ===${NC}"
echo "GC Statistics (last 5 samples, 2 second interval):"
kexec jstat -gcutil "$JAVA_PID" 2000 5 || echo "Cannot get GC stats"
echo ""

# 8. Thread Count and States
echo -e "${BLUE}=== 7. Thread Analysis ===${NC}"
THREAD_COUNT=$(kexec jstack "$JAVA_PID" 2>/dev/null | grep -c "nid=0x" || echo "Cannot get thread count")
echo "Total Threads: $THREAD_COUNT"
echo ""

echo "Thread States:"
kexec jstack "$JAVA_PID" 2>/dev/null | grep "java.lang.Thread.State" | sort | uniq -c || echo "Cannot get thread states"
echo ""

# 9. Check for Deadlocks
echo -e "${BLUE}=== 8. Deadlock Check ===${NC}"
DEADLOCK=$(kexec jstack "$JAVA_PID" 2>/dev/null | grep -c "Found one Java-level deadlock" || echo "0")
if [ "$DEADLOCK" -gt 0 ]; then
    echo -e "${RED}⚠️  DEADLOCK DETECTED!${NC}"
    echo "Deadlocked threads:"
    kexec jstack "$JAVA_PID" 2>/dev/null | grep -A 50 "Found one Java-level deadlock"
else
    echo -e "${GREEN}✓ No deadlock detected${NC}"
fi
echo ""

# 10. Top Classes by Instance Count
echo -e "${BLUE}=== 9. Top 15 Classes by Instance Count ===${NC}"
kexec jmap -histo:live "$JAVA_PID" 2>/dev/null | head -17 || echo "Cannot get class histogram"
echo ""

# 11. Check for OOMKilled
echo -e "${BLUE}=== 10. OOM Check ===${NC}"
OOM_KILLED=$(kubectl get pod "$POD_NAME" -n "$NAMESPACE" -o jsonpath='{.status.containerStatuses[0].lastState.terminated.reason}' 2>/dev/null)
if [ "$OOM_KILLED" = "OOMKilled" ]; then
    echo -e "${RED}⚠️  Pod was OOMKilled in previous restart!${NC}"
else
    echo -e "${GREEN}✓ Pod not killed by OOM${NC}"
fi
echo ""

# 12. Pod Events
echo -e "${BLUE}=== 11. Recent Pod Events ===${NC}"
kubectl describe pod "$POD_NAME" -n "$NAMESPACE" | grep -A 20 "Events:" | tail -20 || echo "Cannot get events"
echo ""

# 13. Health Check Status
echo -e "${BLUE}=== 12. Health Check Status ===${NC}"
LIVENESS=$(kubectl get pod "$POD_NAME" -n "$NAMESPACE" -o jsonpath='{.spec.containers[0].livenessProbe}' 2>/dev/null)
READINESS=$(kubectl get pod "$POD_NAME" -n "$NAMESPACE" -o jsonpath='{.spec.containers[0].readinessProbe}' 2>/dev/null)

if [ -n "$LIVENESS" ]; then
    echo "Liveness probe: Configured"
    kubectl get pod "$POD_NAME" -n "$NAMESPACE" -o jsonpath='{.status.containerStatuses[0].lastState.terminated}' | grep -q "exitCode 137" && echo -e "${YELLOW}  Warning: Previously terminated by liveness probe${NC}" || echo "  Status: OK"
else
    echo "Liveness probe: Not configured"
fi

if [ -n "$READINESS" ]; then
    echo "Readiness probe: Configured"
    kubectl get pod "$POD_NAME" -n "$NAMESPACE" -o jsonpath='{.status.containerStatuses[0].ready}' && echo "  Status: Ready"
else
    echo "Readiness probe: Not configured"
fi
echo ""

# Summary
echo -e "${BLUE}=== Diagnostic Summary ===${NC}"

# Check for issues
ISSUES=0

# Check heap usage
OLD_GEN=$(kexec jstat -gcutil "$JAVA_PID" 2>/dev/null | tail -1 | awk '{print $4}' | sed 's/%//')
if [ -n "$OLD_GEN" ] && [ "$OLD_GEN" -gt 80 ]; then
    echo -e "${RED}⚠️  Old Generation at ${OLD_GEN}% - Potential memory issue${NC}"
    ISSUES=$((ISSUES + 1))
fi

# Check thread count
if [ -n "$THREAD_COUNT" ] && [ "$THREAD_COUNT" -gt 500 ]; then
    echo -e "${YELLOW}⚠️  High thread count: $THREAD_COUNT${NC}"
    ISSUES=$((ISSUES + 1))
fi

# Check for OOM
if [ "$OOM_KILLED" = "OOMKilled" ]; then
    ISSUES=$((ISSUES + 5))
fi

# Check for deadlock
if [ "$DEADLOCK" -gt 0 ]; then
    ISSUES=$((ISSUES + 10))
fi

if [ $ISSUES -eq 0 ]; then
    echo -e "${GREEN}✓ No critical issues detected${NC}"
else
    echo -e "${RED}⚠️  Found $ISSUES issue(s) requiring attention${NC}"
fi

echo ""
echo -e "${BLUE}=== Recommendations ===${NC}"
echo "1. Capture thread dump: kubectl exec -n $NAMESPACE $POD_NAME -- jstack $JAVA_PID > thread_dump.txt"
echo "2. Capture heap dump: kubectl exec -n $NAMESPACE $POD_NAME -- jmap -dump:format=b,file=/tmp/heap.hprof $JAVA_PID"
echo "3. Monitor GC: kubectl exec -n $NAMESPACE $POD_NAME -- jstat -gcutil $JAVA_PID 1000"
echo "4. Stream logs: kubectl logs -n $NAMESPACE $POD_NAME -f"
