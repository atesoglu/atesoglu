# Engineering Judgment

## Engineering Principles

- Complexity becomes most expensive during operations and on-call work.
- Do not fall in love with your own code.
- Every design is a trade-off; there is no universal best solution.
- Every line of code is a maintenance liability.
- Record important designs and decisions.
- Avoid unnecessary dependencies.
- Coding standards prevent repeated arguments.
- Write meaningful commit descriptions.
- Use code review to spread context, not only to police quality.
- Prefer maintainability and simplicity.
- Ask for help when blocked.
- Fix root causes rather than symptoms.
- Software is never truly finished.
- Estimates are not promises.
- Ship early and iterate deliberately.

## People-First Engineering

- Software engineering is more about people than code.
- Code doesn't matter unless it serves the business.
- Know when to hack something together versus when to build a masterpiece.
- Simplifying complex things will take you places.
- Respect the sales, marketing, and legal teams.
- Simple beats clever in the long term.
- Your code won't love you back.

## Software Quality Perspectives

### Modern Perspectives

- **Agile:** Collaboration, flexibility, and short sprints.
- **DevOps:** Collaboration between development and operations, with automation.
- **Human-centered design:** User-centric and accessible software.
- **Microservices:** Decomposed, independently deployable services.
- **Security-focused:** Security integrated from the start.

### Challenges

- Ensuring maintainability while delivering features.
- Balancing speed with stability.
- Keeping up with technology changes.

### Best Practices for Quality

1. **Code review:** Catch bugs and share knowledge.
2. **Automated testing:** Unit, integration, and E2E.
3. **CI/CD:** Automate build, test, and deploy.
4. **Performance monitoring:** Identify bottlenecks in production.
5. **Design patterns:** Ensure maintainable architecture.
6. **Refactoring:** Regularly improve code structure.
7. **Continuous learning:** Learn from failures and successes.
8. **Prioritize security:** Test and review security continuously.

## Applying Abstractions

Abstraction is most effective when it meets a few key criteria:

- It reduces overall cognitive load rather than introducing additional intellectual burden.
- It is intuitive, making it easy to reason about and explain to fellow developers.
- It avoids leaking implementation details, so it does not introduce more overhead or complexity than the value it provides.

## Agile Principles

1. **Early and Continuous Delivery of Valuable Software.** Our highest priority is to satisfy the customer through early and continuous delivery of valuable software.
2. **Embrace Change.** Welcome changing requirements, even late in development. Agile processes harness change for the customer's competitive advantage.
3. **Frequent Delivery.** Deliver working software frequently, from a couple of weeks to a couple of months, with a preference to the shorter timescale.
4. **Business and Developers Together.** Business people and developers must work together daily throughout the project.
5. **Motivated Individuals.** Build projects around motivated individuals. Give them the environment and support they need and trust them to get the job done.
6. **Face-to-Face Conversation.** The most efficient and effective method of conveying information to and within a development team is face-to-face conversation.
7. **Working Software.** Working software is the primary measure of progress.
8. **Sustainable Development.** Agile processes promote sustainable development. The sponsors, developers and users should be able to maintain a constant pace indefinitely.
9. **Technical Excellence.** Continuous attention to technical excellence and good design enhances agility.
10. **Simplicity.** Simplicity—the art of maximizing the amount of work not done—is essential.
11. **Self-Organizing Teams.** The best architectures, requirements and designs emerge from self-organizing teams.
12. **Regular Reflection and Adjustment.** At regular intervals, the team reflects on how to become more effective, then tunes and adjusts its behavior accordingly.

## Maintainability Notes

### Clean Code Critique

**Source:** ["Clean Code" Is Bad. What Makes Code "Maintainable"? Part 1](https://www.youtube.com/watch?v=8ncQrGuunHY) — Internet of Bugs.

The central argument is that code is usually read **bottom-up while debugging**, not top-down like a book. A bug report gives you an error message, log line, or on-screen text; you search for it, find the relevant branch, and walk up the call stack. Code should make that path easy to follow.

Key implications:

- Excessive fragmentation into many tiny classes and methods can make navigation harder, not easier.
- Clever abstractions that hide decision context can turn a debuggable bug into a maze.
- The useful goal is **code isolation**: a change in one part of the system should not break unrelated parts.
- Hiding why a decision was made is dangerous. The rest of the program may need that context to diagnose a production issue.
- Unit tests and SOLID principles are not enough. A codebase can follow all of them and still be in a "whack-a-mole" state where every fix breaks something else.
- Maintainable code is not code that cannot have bugs. It is code that lets you find the bug, fix it, and add a test so it does not return.
- If a bug cannot be reproduced easily, that is a sign the code is hard to observe and navigate, not evidence that the bug does not matter.

### Five Common Design Mistakes

**Source:** [5 Mistakes That Make Your Code Unmaintainable](https://www.youtube.com/watch?v=G9FOfcVQNg4) — CodeOpinion.

The source identifies five common mistakes that make software hard to maintain:

1. **Invalid state and data consistency problems** caused by poor control over what changes state.
2. **Implicit code** where CRUD or entity operations hide the actual workflow.
3. **Useless indirection** that adds layers without reducing complexity.
4. **Playing the "what if" game** and building for hypothetical requirements.
5. **Not managing workflows properly**, so important business processes are scattered across the codebase.

The common thread is the same as the first critique: when the important decisions and workflow are hidden, debugging and change become expensive.
