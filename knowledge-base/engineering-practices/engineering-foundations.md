# Engineering Foundations

## Data Structures and Algorithms

They told me data structures and algorithms were useless at work. They were wrong.

You don't need data structures and algorithms to build simple solutions to common problems, many of those have already been abstracted away for convenience. But having a solid grasp of them gives you the knowledge, mindset and creativity to tackle more complex challenges. That intrinsic understanding is what will set you apart from someone simply using an LLM going forward.

Lesson: Invest in learning data structures, algorithms and design patterns.

Once you know them, you start seeing the same patterns across different codebases, frameworks and systems. It saves you time, helps you write cleaner code and makes it way easier to work with large teams and large codebases.

Finally, if you want a shot at companies like FAANG, strong fundamentals are not optional. They are the price of admission.

## Design Patterns

### Creational Patterns
- Singleton - Ensures a class has only one instance and provides a global access point to it.
- Factory Method - Defines an interface for creating an object but lets subclasses decide which class to instantiate.
- Abstract Factory - Provides an interface for creating families of related objects without specifying their concrete classes.
- Builder - Separates object construction from its representation to create complex objects step by step.
- Prototype - Creates new objects by copying an existing object instead of instantiating from scratch.

### Structural Patterns
- Adapter - Allows incompatible interfaces to work together by acting as a bridge.
- Decorator - Dynamically adds responsibilities to an object without modifying its structure.
- Facade - Provides a simplified interface to a complex system.
- Proxy - Acts as a placeholder or intermediary to control access to an object.
- Flyweight - Minimizes memory usage by sharing as much data as possible with similar objects.
- Bridge - Decouples an abstraction from its implementation so the two can evolve independently.
- Composite - Treats individual objects and compositions of objects uniformly using a tree structure.

### Behavioral Patterns
- Observer - Defines a dependency so that when one object changes state, all dependents are notified.
- Strategy - Defines a family of algorithms, encapsulates them and makes them interchangeable.
- Command - Encapsulates a request as an object, allowing parameterization and queuing of operations.
- Mediator - Centralizes communication between objects to reduce direct dependencies.
- Memento - Captures and restores an object's internal state without violating encapsulation.
- State - Allows an object to alter its behavior when its internal state changes.
- Template Method - Defines the skeleton of an algorithm while letting subclasses implement specific steps.
- Visitor - Allows adding new operations to existing object structures without modifying their classes.
- Chain of Responsibility - Passes a request along a chain of handlers until one processes it.
- Interpreter - Defines a grammar representation and an interpreter to evaluate sentences in a language.
- Iterator - Provides a way to sequentially access elements of a collection without exposing its internal structure.

## SOLID Principles

### 1. Single-Responsibility Principle (SRP)

A class should have **one and only one reason to change**, meaning that a class should have only one job.

### 2. Open-Closed Principle (OCP)

Objects or entities should be **open for extension but closed for modification**.

### 3. Liskov Substitution Principle (LSP)

Every subclass or derived class should be **substitutable for their base or parent class**.

### 4. Interface Segregation Principle (ISP)

A client should **never be forced to implement an interface that it doesn't use**, or clients shouldn't be forced to depend on methods they do not use.

### 5. Dependency Inversion Principle (DIP)

Entities must **depend on abstractions, not on concretions**. The high-level module must not depend on the low-level module, but both should depend on abstractions.
