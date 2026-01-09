# Exception Reference Guide

Comprehensive reference for common Java exceptions and their root causes in production.

## Table of Contents

- [Exception Analysis Workflow](#exception-analysis-workflow)
- [Common Exception Types](#common-exception-types)
- [Framework-Specific Exceptions](#framework-specific-exceptions)

## Exception Analysis Workflow

### Step 1: Collect Full Stack Traces

```bash
# From ELK/Loki
"Exception" AND service="payment-service" AND @timestamp >= now()-1h

# From application logs
kubectl logs <pod-name> --tail=1000 | grep -A 50 "Exception"

# Live monitoring
kubectl logs <pod-name> -f | grep --line-buffered "Exception"
```

### Step 2: Identify Root Cause

1. **Start from the bottom** - The last "Caused by" is usually the root cause
2. **Work upward** - Trace how it propagated through the stack
3. **Find the trigger** - What operation caused this?

### Step 3: Categorize by Type

| Category | Exceptions |
|----------|------------|
| Null/Value | NPE, IllegalArgumentException, NumberFormatException |
| State | IllegalStateException, NoSuchElementException |
| Index | IndexOutOfBoundsException, ArrayIndexOutOfBoundsException |
| Concurrency | ConcurrentModificationException, TimeoutException |
| IO | IOException, FileNotFoundException, SocketTimeoutException |
| SQL | SQLException, DataIntegrityViolationException |
| Class | ClassNotFoundException, NoSuchMethodError, NoClassDefFoundError |

### Step 4: Check for Patterns

```bash
# Count exceptions by type
"Exception" | stats count by exception_class

# Find exceptions by request path
"Exception" AND path="/api/v1/payment" | stats count by exception_class

# Correlate with deployments
"Exception" | stats count by exception_class, version
```

## Common Exception Types

### NullPointerException

**Most common exception in Java**

**Common Causes**:
```java
// 1. Uninitialized field
private String name;
public void method() {
    name.length();  // NPE
}

// 2. Method returning null
String value = getValue();
value.toString();  // NPE if getValue() returns null

// 3. Empty collection check
if (list.size() > 0) {  // NPE if list is null
    list.get(0);
}

// 4. Autoboxing null
Integer count = null;
int c = count;  // NPE
```

**Detection Pattern**:
```bash
# Find NPEs by line of code
"NullPointerException" AND "com.example.Service.java:125"
```

**Prevention**:
- Use `@Nullable` / `@NonNull` annotations
- Use `Optional<T>` for return values that may be null
- Null checks: `Objects.requireNonNull(value, "message")`
- Use `StringUtils.isEmpty()` instead of manual null checks

### IllegalStateException

**Meaning**: Object in invalid state for requested operation

**Common Causes**:
```java
// 1. Entity not saved
User user = new User();
user.setId(123);
repository.save(user);  // ISE - transient instance with ID

// 2. Wrong lifecycle phase
entityManager.close();
entity.getName();  // ISE - session closed

// 3. Duplicate initialization
servlet.init(config);
servlet.init(config);  // ISE - already initialized

// 4. Wrong order
queue.poll();  // ISE - not started
queue.start();
```

**Common in**:
- JPA/Hibernate lifecycle issues
- Spring context initialization
- Service state management

### IllegalArgumentException

**Meaning**: Method argument invalid

**Common Causes**:
```java
// 1. Negative where positive required
list.subList(1, -1);  // IAE - end index negative

// 2. Wrong type
new ArrayList<String>().add(123);  // IAE - String expected

// 3. Enum conversion
Enum.valueOf(Status.class, "INVALID");  // IAE - no such enum
```

**Detection**: Check parameter validation at entry point

### NumberFormatException

**Meaning**: String to number conversion failed

**Common Causes**:
```java
// 1. Non-numeric string
Integer.parseInt("abc");  // NFE

// 2. Empty string
Integer.parseInt("");  // NFE

// 3. Out of range
Integer.parseInt("9999999999");  // NFE

// 4. Null input
Integer.parseInt(null);  // NPE, not NFE
```

**Prevention**:
```java
try {
    int value = Integer.parseInt(input);
} catch (NumberFormatException e) {
    log.error("Invalid number: {}", input);
    // Handle gracefully
}

// Or use validation
@Min(1) @Max(100)
private int quantity;
```

### IndexOutOfBoundsException / ArrayIndexOutOfBoundsException

**Meaning**: Accessed index outside collection/array bounds

**Common Causes**:
```java
// 1. Off-by-one errors
for (int i = 0; i <= list.size(); i++) {  // Should be <
    list.get(i);
}

// 2. Empty collection
String first = list.get(0);  // IOOBE if empty

// 3. Concurrent modification
List<String> list = new ArrayList<>(Arrays.asList("a", "b"));
list.remove(1);
String item = list.get(1);  // IOOBE
```

**Prevention**:
```java
// Always check bounds
if (i >= 0 && i < list.size()) {
    list.get(i);
}

// Or use getOrDefault
list.getOrDefault(i, defaultValue);
```

### ConcurrentModificationException

**Meaning**: Collection modified while iterating

**Common Causes**:
```java
// 1. Modify during iteration
for (String item : list) {
    if (item.equals("remove")) {
        list.remove(item);  // CME
    }
}

// 2. Nested iteration
for (Item item : items) {
    for (Item sub : item.getSubItems()) {
        items.remove(item);  // CME
    }
}
```

**Fix**:
```java
// Use iterator explicitly
Iterator<String> iter = list.iterator();
while (iter.hasNext()) {
    String item = iter.next();
    if (item.equals("remove")) {
        iter.remove();  // Safe
    }
}

// Or collect items to remove, then remove after
List<String> toRemove = list.stream()
    .filter(item -> item.equals("remove"))
    .collect(Collectors.toList());
list.removeAll(toRemove);
```

### TimeoutException

**Meaning**: Operation didn't complete in time

**Common Causes**:
1. **Slow downstream service** - Database, API call
2. **Deadlock** - Thread waiting on lock
3. **Resource exhaustion** - Connection pool full
4. **Infinite loop** - Logic error

**Detection**:
```bash
# Find timeouts with context
"TimeoutException" AND "service=payment" AND "timeout=5000"

# Check correlation
"TimeoutException" | stats count by downstream_service
```

**Solutions**:
- Increase timeout if operation legitimately takes longer
- Fix slow query/method
- Add circuit breaker for failing services
- Implement retry with exponential backoff

### SocketTimeoutException

**Specific to network timeouts**

**Types**:
- `ConnectTimeoutException` - Couldn't establish connection
- `ReadTimeoutException` - Connection established but no data

**Common in**:
- HTTP client timeouts
- Database connection timeouts
- RPC call timeouts

**Configuration**:
```java
// OkHttp example
OkHttpClient client = new OkHttpClient.Builder()
    .connectTimeout(10, TimeUnit.SECONDS)
    .readTimeout(30, TimeUnit.SECONDS)
    .writeTimeout(30, TimeUnit.SECONDS)
    .build();

// RestTemplate
RestTemplate restTemplate = new RestTemplateBuilder()
    .setConnectTimeout(Duration.ofSeconds(10))
    .setReadTimeout(Duration.ofSeconds(30))
    .build();
```

### NoSuchElementException

**Meaning**: Requested element doesn't exist

**Common Causes**:
```java
// 1. Empty optional
optional.get();  // NSEE

// 2. Iterator without elements
Iterator<String> iter = emptyList.iterator();
iter.next();  // NSEE

// 3. Enumeration without elements
enum.nextElement();  // NSEE
```

**Fix**:
```java
// Always check Optional
if (optional.isPresent()) {
    optional.get();
}

// Or use orElse/orElseGet
String value = optional.orElse("default");
```

### ClassNotFoundException / NoClassDefFoundError

**Meaning**: Class not found at runtime

**Common Causes**:
1. **Missing dependency** - JAR not included
2. **Version mismatch** - Class exists in different version
3. **Classpath issue** - Wrong classpath order
4. **ProGuard/R8** - Class renamed/removed in build

**Detection**:
```bash
# Check if class exists in JAR
jar tf myapp.jar | grep "com/example/MissingClass"

# Find which JAR contains class
grep -r "com/example/MissingClass" /path/to/jars/*
```

**Fix**:
```xml
<!-- Add missing dependency -->
<dependency>
    <groupId>com.example</groupId>
    <artifactId>missing-library</artifactId>
    <version>1.0.0</version>
</dependency>
```

### NoSuchMethodError

**Meaning**: Method signature mismatch

**Common Causes**:
1. **Version conflict** - Different versions of same library
2. **Compile vs runtime** - Compiled against one version, running with another
3. **Transitive dependency** - Dependency pulling in incompatible version

**Detection**:
```bash
# Find duplicate classes on classpath
mvn dependency:tree | grep "duplicate"

# Or use Gradle
./gradlew dependencyInsight --dependency <library-name>
```

**Fix**:
```xml
<!-- Exclude conflicting transitive dependency -->
<dependency>
    <groupId>com.example</groupId>
    <artifactId>some-lib</artifactId>
    <version>2.0.0</version>
    <exclusions>
        <exclusion>
            <groupId>com.conflict</groupId>
            <artifactId>bad-lib</artifactId>
        </exclusion>
    </exclusions>
</dependency>

<!-- Or force specific version -->
<dependency>
    <groupId>com.conflict</groupId>
    <artifactId>bad-lib</artifactId>
    <version>1.5.0</version>
</dependency>
```

## Framework-Specific Exceptions

### Spring Framework

#### TransactionException

**Causes**:
- Transaction timeout
- Invalid transaction state
- Database connection issue

**Detection**:
```java
@Transactional(timeout = 30)  // 30 second timeout
public void longRunningMethod() { }
```

#### BeanCreationException

**Causes**:
- Circular dependency
- Missing constructor
- Configuration error
- Autowiring failure

**Fix**: Check bean configuration and dependency injection

### Spring Data / JPA

#### EntityNotFoundException

**Causes**:
- `getReference()` called with non-existent ID
- Lazy loading fails (entity deleted)

**Fix**: Use `findById()` instead of `getReference()` if unsure

#### OptimisticLockingFailureException

**Causes**:
- Concurrent updates to same entity
- Version mismatch

**Fix**: Implement retry logic or version checking

```java
@Version
private Long version;
```

#### InvalidDataAccessResourceUsageException

**Causes**:
- Invalid SQL syntax
- Table/column doesn't exist
- Type mismatch in query

**Detection**: Check SQL query and schema

### Hibernate

#### LazyInitializationException

**Message**: "could not initialize proxy - no Session"

**Causes**:
- Accessing lazy-loaded collection outside transaction
- Session closed before accessing lazy relation

**Fix**:
```java
// 1. Use @Transactional with proper scope
@Transactional
public User getUserWithOrders(Long id) {
    User user = userRepository.findById(id).get();
    user.getOrders().size();  // Works within transaction
    return user;
}

// 2. Use JOIN FETCH
@Query("SELECT u FROM User u LEFT JOIN FETCH u.orders WHERE u.id = :id")
User findByIdWithOrders(@Param("id") Long id);

// 3. Use entity graph
@EntityGraph(attributePaths = {"orders"})
User findById(Long id);
```

#### NonUniqueObjectException

**Causes**:
- Same entity identity in session with different instances
- Re-attaching detached entity without merge

**Fix**: Use `merge()` instead of `save()` for detached entities

### Database (SQL)

#### SQLException (various)

**Common SQL states**:
- `08001` - Connection refused
- `22001` - String data too long
- `23000` - Integrity constraint violation
- `40001` - Serialization failure (deadlock)
- `08004` - Connection rejected

**Detection**:
```java
try {
    jdbcTemplate.update(sql, params);
} catch (DataAccessException e) {
    if (e.getRootCause() instanceof SQLException) {
        SQLException sqlEx = (SQLException) e.getRootCause();
        String state = sqlEx.getSQLState();
        // Handle by SQL state
    }
}
```

#### DataIntegrityViolationException

**Causes**:
- Foreign key constraint violation
- Unique constraint violation
- Not null constraint violation

**Fix**: Ensure data integrity before insert/update

### JSON Processing

#### JsonProcessingException / JsonParseException

**Causes**:
- Invalid JSON syntax
- Unexpected character
- Truncated JSON

**Fix**: Validate JSON before parsing

#### UnrecognizedPropertyException

**Causes**:
- JSON property not mapped in Java class
- Typos in property names

**Fix**:
```java
@JsonIgnoreProperties(ignoreUnknown = true)
public class MyClass {
    // Unknown properties will be ignored
}
```

### HTTP Client

#### HttpClientErrorException (4xx)

**Causes**:
- `400` - Bad Request
- `401` - Unauthorized
- `403` - Forbidden
- `404` - Not Found
- `409` - Conflict

**Fix**: Check request payload, authentication, resource existence

#### HttpServerErrorException (5xx)

**Causes**:
- `500` - Internal Server Error
- `502` - Bad Gateway
- `503` - Service Unavailable
- `504` - Gateway Timeout

**Fix**: Downstream service issue, check logs, implement retry

#### ResourceAccessException

**Causes**:
- Connection timeout
- Read timeout
- Network unreachable

**Fix**: Check network, increase timeout, implement circuit breaker

## Exception Prevention Checklist

| Practice | Implementation |
|----------|----------------|
| **Null safety** | Use `@NonNull`, `Optional<T>`, null checks |
| **Input validation** | `@Valid`, `@NotNull`, custom validators |
| **Resource cleanup** | try-with-resources, `@PreDestroy` |
| **Transaction boundaries** | Proper `@Transactional` scope |
| **Async error handling** | Handle `CompletableFuture` exceptions |
| **Logging** | Log exceptions with context |
| **Monitoring** | Alert on exception rate spikes |

## Quick Analysis Commands

```bash
# Top exceptions by count
kubectl logs <pod> --tail=10000 | grep "Exception" | awk '{print $NF}' | sort | uniq -c | sort -rn | head -20

# Exceptions in last hour
kubectl logs <pod> --since=1h | grep -A 20 "Exception"

# Find exceptions by request ID
kubectl logs <pod> | grep -A 30 "request_id=abc123"

# Monitor exceptions live
kubectl logs <pod> -f | grep --line-buffered -E "(Exception|Error)" | tee exceptions.log
```
