# Architecture and Boundaries

## Loosely Coupled Monolith

A loosely coupled monolith is a single solution organized around strict bounded contexts and asynchronous messaging. The goal is to avoid both a big ball of mud and an unnecessary jump to microservices.

### Core Idea

- Define clear boundaries for each part of the system. The term **bounded context** comes from domain-driven design, but the practical point is to decide what belongs together and what must stay independent.
- Use asynchronous messaging between bounded contexts rather than direct synchronous calls.
- Organize each bounded context with separate contracts, implementation, and tests.
- Keep the system deployable as a monolith while preserving the option to split physical deployment artifacts later.
- Treat boundaries as a design decision, not a deployment topology decision.

### 2025 Update

The later edition reinforces three points:

- **Cohesion:** Keep related behavior together.
- **Coupling:** Manage dependencies deliberately rather than assuming a monolith means tight coupling.
- **Logical vs. physical boundaries:** Modules and projects are logical boundaries; they do not have to become separate deployables. A single codebase can still produce multiple deployment artifacts, such as an HTTP API host and a background worker.

### .NET Structure

- Use a top-level ASP.NET Core host for the HTTP API.
- Use a worker or message processor for messages from the message broker.
- Give each bounded context its own set of projects:
  - **Contracts:** Messages and interfaces shared with other contexts.
  - **Implementation:** Domain and application logic.
  - **Tests:** Tests for that context.
- Give each bounded context its own database rather than sharing one database schema across contexts.

### When to Split Deployment

The monolith can remain a single deployable for a long time. Split out a separate process or deployment artifact when there is a concrete operational reason, such as different scaling needs, isolation requirements, or a background workload that should not compete with the API.

### Source Notes

#### Creating a Loosely Coupled Monolith

**Source:** [Creating a Loosely Coupled Monolith](https://www.youtube.com/watch?v=48C-RsEu0BQ) — CodeOpinion.

> Not every system needs microservices. Often it is better to create a monolith driven by asynchronous messaging and strict boundaries. The key point is having boundaries. A bounded context is about defining the boundaries of a particular part of the system.

#### Loosely Coupled Monolith — 2025 Edition

**Source:** [Loosely Coupled Monolith — Software Architecture — 2025 Edition](https://www.youtube.com/watch?v=GOIYREEANEM) — CodeOpinion.

> The 2025 edition focuses on cohesion, managing coupling, and realizing that logical boundaries are not physical boundaries.

#### Solution and Project Structure

**Source:** [Solution & Project Structure of a Loosely Coupled Monolith](https://www.youtube.com/watch?v=-1DU9c95ERs) — CodeOpinion.

> The structure has two top-level processes: an ASP.NET Core HTTP server and a message processor. Below them are bounded contexts, each with contracts, implementation, and tests, and each with its own database.

## Service Boundaries and Domain Modeling

### Service Boundaries and Splitting Entities

**Source:** [Defining Service Boundaries by Splitting Entities](https://www.youtube.com/watch?v=lGvYHmvXiyk) — CodeOpinion.

A useful way to find boundaries is to start with entities and inspect their properties. If an entity has many properties that are used by different parts of the business, it probably should not live in one service as a single shared object.

The anti-pattern is **"Entity as a Service"**: assuming an entity must live entirely in one context and that every other context must call that service to get it.

Instead, the same conceptual entity can appear in multiple bounded contexts, sharing an identifier but owning different data:

- **Catalog:** product identity, name, and description.
- **Sales:** sale price and available-to-promise (ATP).
- **Purchasing:** vendor cost and vendor or manufacturer details.
- **Warehouse:** quantity on hand.

Each context owns the data it needs and uses messages or events to keep its view current. For example, purchasing can publish an event when an order is placed, invoicing can publish an event when a customer order is invoiced, and the warehouse can publish inventory-adjusted events. Sales uses those events to maintain its ATP number and enforce ordering rules.

Heuristics:

- Look at the entity's properties and ask which context actually owns each one.
- Do not require an entity to live in only one place.
- Share the identifier, not all the data.
- If an entity has many unrelated properties used by different contexts, split it.
- Use events to maintain context-specific projections instead of synchronous calls to the producer.

### Thin vs. Fat Events

**Source:** [Thin or Fat Events? Are your boundaries right?](https://www.youtube.com/watch?v=vDtK-ccQWkw) — CodeOpinion.

- **Fat events** carry full state. They often start thin and grow as more consumers are added.
- **Thin events** carry identifiers only. Consumers fetch the data they need from their own context rather than calling the producer synchronously.
- **Delta events** carry partial changes and tend to couple consumers to the producer's internal model.

Thin events are usually the safer default because they keep the producer from becoming a shared data source. The consumer should resolve the data it needs from its own context, not from the producer's database or a synchronous query back to the producer.

### Transaction Script vs. DDD

**Source:** [From Transaction Scripts to Domain Models: A Refactoring Journey](https://milanjovanovic.tech/blog/from-transaction-scripts-to-domain-models-a-refactoring-journey) — Milan Jovanović.

Do not force Domain-Driven Design into every feature. For straightforward workflows, a simple **Transaction Script** can be the right starting point.

A transaction script handles a single request in a direct, readable way:

1. Validate the input data.
2. Calculate the result and apply the business logic.
3. Persist the changes.
4. Return the response.

This can be easy to read and test while the workflow remains simple. Avoid treating a fixed percentage of CRUD scenarios as a universal rule; choose based on the complexity and change patterns of the business rules.

Switch to a richer domain model when the business logic becomes "chatty": too many `if`/`else` branches, complicated state transitions, or rules that are hard to track in a single method.

## Why Rewrite?

- Splitting up monoliths is about capabilities and not code.
- Much of the code is specific to the monolith and won't be usable.
- You miss the opportunity to improve code
- You miss the opportunity to use the right tool for the job
- It's rarely faster than starting from scratch
- Exception: complex orthogonal calculations and logic.
