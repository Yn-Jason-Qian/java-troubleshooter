# Java Troubleshooter

一个全面的 Java 后端线上问题排查技能，专为 Kubernetes 环境设计。

## 功能特性

支持以下类型的问题诊断：

- **性能问题** - CPU 占用高、内存泄漏、慢查询、GC 问题
- **异常错误** - 应用崩溃、NPE、超时错误、堆栈跟踪分析
- **并发问题** - 死锁、线程池耗尽、竞争条件
- **资源约束** - OOM、文件描述符限制、连接池耗尽

## 工具支持

- **JDK 标准工具**: jps, jstat, jmap, jstack, jinfo
- **日志系统**: ELK/Loki
- **监控系统**: Prometheus/Grafana
- **容器平台**: Kubernetes

## 技能结构

```
java-troubleshooter/
├── SKILL.md                    # 主技能文件（元数据和工作流程）
├── references/                 # 参考文档
│   ├── jdk-tools.md           # JDK 工具完全参考
│   ├── memory-issues.md       # 内存问题排查指南
│   ├── exceptions.md          # 异常错误排查指南
│   └── concurrency.md         # 并发线程问题排查指南
└── scripts/                    # 诊断脚本
    └── k8s-diagnostics.sh     # K8s 环境一键诊断脚本
```

## 快速开始

### 1. 将技能添加到 Claude Code

将 `java-troubleshooter.skill` 文件放置到你的技能目录中。

### 2. 触发技能

技能会在以下场景自动触发：

**关键词触发**:
- "CPU high", "memory leak", "OOM", "slow", "timeout"
- "deadlock", "thread dump", "heap dump", "crash"
- "exception", "error", "production issue", "troubleshoot"

**问题类型**:
- 性能问题、异常错误排查、并发线程问题

**部署环境**:
- Kubernetes 容器环境

### 3. 使用诊断脚本

在 K8s 环境中快速诊断 Java Pod：

```bash
# 给脚本添加执行权限
chmod +x scripts/k8s-diagnostics.sh

# 运行诊断（会检查 JVM、GC、线程、死锁等）
./scripts/k8s-diagnostics.sh <namespace> <pod-name> [container-name]

# 示例
./scripts/k8s-diagnostics.sh production payment-service-12345 payment-service
```

诊断脚本输出包括：
- Pod 状态和资源使用
- JVM 配置和堆使用情况
- 线程数量和状态分布
- 死锁检测
- Top 15 类的实例统计
- OOM 检查
- 健康检查状态

## 常见问题诊断流程

### CPU 高占用问题

```bash
# 1. 找到 Java 进程
kubectl exec -it <pod> -- jps -l

# 2. 按线程查看 CPU 占用
kubectl exec -it <pod> -- top -H

# 3. 获取线程堆栈
kubectl exec -it <pod> -- jstack <pid> > thread_dump.txt

# 4. 将线程 ID（十进制）转为十六进制
printf '%x' <thread-pid>

# 5. 在线程转储中查找 nid=0x<hex-thread-id>
```

### 内存泄漏排查

```bash
# 1. 监控堆使用趋势
kubectl exec -it <pod> -- jstat -gc <pid> 5000 100

# 2. 捕获堆转储
kubectl exec -it <pod> -- jmap -dump:format=b,file=/tmp/heap.hprof <pid>

# 3. 复制到本地分析
kubectl cp <pod>:/tmp/heap.hprof ./heap.hprof

# 4. 使用 MAT (Memory Analyzer Tool) 分析
```

### 死锁检测

```bash
# 自动检测死锁
kubectl exec -it <pod> -- jstack <pid> | grep -A 20 "Found one Java-level deadlock"
```

### 慢查询分析

```bash
# 从日志中查找慢查询
kubectl logs <pod> | grep "slow query"

# 检查连接池状态
kubectl logs <pod> | grep "hikaricp"
```

## 参考文档

### JDK 工具参考 (`references/jdk-tools.md`)

完整的 JDK 诊断工具使用指南：
- **jps** - 列出 Java 进程
- **jstat** - JVM 统计监控
- **jmap** - 内存映射和堆转储
- **jstack** - 线程堆栈
- **jinfo** - JVM 配置信息

### 内存问题指南 (`references/memory-issues.md`)

- OutOfMemoryError 类型分析
- 内存泄漏检测步骤
- 常见内存泄漏模式
- 堆转储分析技巧
- GC 调优建议

### 异常排查指南 (`references/exceptions.md`)

- 异常分析工作流程
- 常见异常类型及根因
- 框架特定异常
- 异常预防最佳实践

### 并发问题指南 (`references/concurrency.md`)

- 线程状态分析
- 死锁检测与解决
- 线程池问题诊断
- 锁竞争优化
- 常见并发 Bug

## 贡献

欢迎提交 Issue 和 Pull Request！

## 许可

MIT License
