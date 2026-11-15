# .NET Service Practices

## Minimal APIs vs Controllers

Minimal APIs and controllers sit at opposite ends of a spectrum. In between are Mediator, repository, CQRS, and DDD-style abstractions. The useful question is not which endpoint style is correct, but how much indirection the application earns. Controllers can be perfectly adequate; abstractions should reduce complexity rather than merely relocate it.

**Source:** [Minimal APIs, CQRS, DDD... Or Just Use Controllers?](https://www.youtube.com/watch?v=FR64isPs5Vs) — CodeOpinion.

## Async, Task, and ValueTask

The original method uses `async` but contains no `await`, so the compiler warns because `async` is unnecessary and adds overhead.

Recommended approaches:

1. **Synchronous result with `Task`** (safe, idiomatic):

```csharp
return Task.FromResult(new RiskFactor(...));
```

* No state machine
* Exceptions propagate naturally
* Standard when implementing async signatures for synchronous work

2. **Synchronous result with `ValueTask`** (micro-optimization for hot paths):

```csharp
return ValueTask.FromResult(new RiskFactor(...));
```

* Avoids heap allocation of `Task`
* Best for frequently called, synchronous methods
* Should only be awaited once per call

**Notes:**

* `try/catch` + `Task.FromException` is unnecessary; exceptions already propagate.
* If this method were truly async (I/O bound), `Task` with `async/await` would be correct.
* Use `ValueTask` only for performance-sensitive, internal hot paths; otherwise, `Task.FromResult` is safer.

## Error Handling and the Result Pattern

### 1. The Problem with Exceptions for Flow Control

Exceptions are often described as "landmines" sprinkled throughout the code. When used for business logic (like validation failures), they introduce several issues:

- **Interface Dishonesty**: Method signatures like `bool CreateUser(...)` lie if they can throw a `ValidationException`. The caller has no idea it needs to catch anything.
- **Hidden Control Flow**: Exceptions act like a "GOTO" call, jumping straight to a middleware or a catch block, making it hard to trace the application flow.
- **Performance Cost**: Throwing and catching exceptions is significantly more expensive than returning objects. Benchmarks show a ~40-50% performance drop when spamming exceptions in high-load scenarios.

> [!TIP]
> **Performance Benchmark**: In high-load tests (using k6), APIs using the Result pattern handled ~34k requests/sec, while those throwing exceptions for validation dropped to ~19k requests/sec.

### 2. The Golden Rule of Errors vs. Exceptions

A simple heuristic for deciding when to throw or return:

- **Errors (Return)**: Use for expected, recoverable outcomes (e.g., validation failed, user not found, unauthorized). These are for **users** and **consuming code**.
- **Exceptions (Throw)**: Use for truly exceptional, unrecoverable situations (e.g., database connection down, out of memory, disk full). These are for **developers** and **sysadmins**.

### 3. Implementing the Result Pattern (C# 12+)

The Result pattern encapsulates the outcome of an operation (Success or Failure) into a single object.

#### Basic Result Implementation
Using modern C# features like Primary Constructors and `switch` expressions:

```csharp
public readonly struct Result<TValue>
{
    private readonly TValue? _value;
    private readonly Exception? _error;

    public bool IsSuccess => _error is null;
    public bool IsFailure => !IsSuccess;

    private Result(TValue value) => _value = value;
    private Result(Exception error) => _error = error;

    public static implicit operator Result<TValue>(TValue value) => new(value);
    public static implicit operator Result<TValue>(Exception error) => new(error);

    public TResult Match<TResult>(
        Func<TValue, TResult> onSuccess,
        Func<Exception, TResult> onFailure) =>
        IsSuccess ? onSuccess(_value!) : onFailure(_error!);
}
```

#### Usage in a Service
```csharp
public async Task<Result<Customer>> CreateAsync(CreateCustomerRequest request)
{
    var validationResult = await _validator.ValidateAsync(request);
    if (!validationResult.IsValid)
    {
        return new ValidationException(validationResult.Errors); // Implicitly converted to Result
    }

    var customer = request.ToDomain();
    await _repository.AddAsync(customer);

    return customer; // Implicitly converted to Result
}
```

#### Usage in a Controller
```csharp
[HttpPost]
public async Task<IResult> Create(CreateCustomerRequest request)
{
    var result = await _service.CreateAsync(request);

    return result.Match(
        customer => Results.Created($"/customers/{customer.Id}", customer),
        error => error switch
        {
            ValidationException ve => Results.BadRequest(ve.ToProblemDetails()),
            _ => Results.InternalServerError()
        });
}
```

### 4. Pragmatic Trade-offs

While the Result pattern improves clarity and performance, consider these trade-offs:

- **Verbosity**: It requires more boilerplate in method signatures and caller handling (e.g., `.Match()`).
- **Overkill for Private Methods**: For small, internal helper methods where logic is simple, returning a nullable or specialized type might be sufficient.
- **Library Selection**: For professional production apps, consider using well-tested libraries like `OneOf` (for Discriminated Unions) or `FluentResults`.

**References:**
- Based on insights from Derek Martin (CodeOpinion) and Nick Chapsas.

## Resilience and Stability Patterns

### 1. Why Resilience Matters
In a distributed system, failure is inevitable. Networks fail, third-party APIs go down and databases become slow. Resilience patterns reduce the chance that a failure in one component becomes a cascading failure across the entire system.

### 2. Core Stability Patterns

#### Circuit Breaker 🔌
Prevents an application from repeatedly trying to execute an operation that is likely to fail.
- **Closed**: Requests flow normally. If failure threshold is reached, it "trips" to Open.
- **Open**: Requests fail immediately without attempting the operation. This gives the system time to recover.
- **Half-Open**: After a timeout, it allows a limited number of test requests. If they succeed, it closes back to normal.

#### Bulkheads 🚢
Inspired by ship design, where a hull is divided into watertight compartments.
- **Concept**: Split your service's resources (e.g., thread pools, memory) into distinct "pockets."
- **Benefit**: If one pool (e.g., for a slow third-party API) is exhausted, other parts of the system remain operational.

#### Retry with Jitter 🔄
Automatically retrying a failed operation.
- **Exponential Backoff**: Increasing the wait time between retries (e.g., 1s, 2s, 4s).
- **Jitter**: Adding a small random delay to the wait time.
- **Why?**: Prevents "thundering herd" problems where many clients retry at the exact same millisecond, overwhelming the recovering service.

### 3. Implementation in .NET (Polly)

Polly is a widely used resilience library for .NET.

```csharp
// Define a combined strategy
var pipeline = new ResiliencePipelineBuilder()
    .AddRetry(new RetryStrategyOptions
    {
        MaxRetryAttempts = 3,
        BackoffType = DelayBackoffType.Exponential,
        UseJitter = true
    })
    .AddCircuitBreaker(new CircuitBreakerStrategyOptions
    {
        FailureRatio = 0.5,
        SamplingDuration = TimeSpan.FromSeconds(10),
        MinimumThroughput = 8
    })
    .Build();

// Execute an operation
await pipeline.ExecuteAsync(async cancellationToken =>
{
    await _externalService.CallAsync(cancellationToken);
});
```

### 4. Best Practices
- **Apply at the Boundary**: Use resilience patterns whenever you cross a network or process boundary.
- **Monitor the Breakers**: Always log and monitor when a circuit breaker trips so you are alerted to underlying system degradation.
- **Fail Fast**: If a bulkhead is full or a circuit is open, fail fast to preserve resources for other requests.
