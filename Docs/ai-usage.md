# AI Usage Disclosure

## 1. Overview

ChatGPT was the primary AI tool used throughout the development of this AI Gateway SRE assessment project.

It was used as a development assistant to generate application code, prepare deployment configurations, create automation scripts, troubleshoot issues, prepare testing instructions, and organize project documentation.

AI assistance helped reduce manual effort and maintain consistency across development, testing, and documentation activities.

## 2. Areas Where AI Assistance Was Used

### 2.1 Application Code Generation

ChatGPT was used to generate the initial application code for both services:

- AI Gateway application.
- Mock LLM Provider application.

The generated code provided the initial implementation of request handling, provider communication, failure simulation, retry mechanisms, timeout handling, circuit breakers, and metrics exposure.

The generated code was reviewed and adapted according to the project requirements.

### 2.2 Helm Charts and Templates

ChatGPT was used to generate Helm charts and Kubernetes deployment templates for both applications.

AI assistance included generating and organizing:

- Helm chart structure.
- Chart configuration files.
- Deployment templates.
- Service templates.
- Application configuration through values files.
- Container image and environment variable configuration.

The generated configurations were reviewed and adjusted to match the actual application requirements.

### 2.3 Automated Testing Scripts

ChatGPT was used to generate automated Bash and PowerShell scripts for testing the Gateway.

These scripts were designed to:

- Configure Mock LLM failure scenarios.
- Generate traffic against the Gateway.
- Execute multiple requests.
- Support configurable request counts and concurrency.
- Capture HTTP response codes and request latency.
- Generate test reports.

The scripts automated repetitive testing activities and reduced the need to manually configure and execute every test.

### 2.4 Monitoring Installation Scripts

ChatGPT was used to generate Bash and PowerShell scripts for installing and cleaning up monitoring components.

These scripts automate the installation and configuration of Prometheus and Grafana using Helm.

They also help configure Prometheus to scrape the Gateway metrics endpoint and configure Grafana to use Prometheus as its data source.

### 2.5 Manual Testing Instructions and API Requests

ChatGPT was used to prepare documentation and step-by-step instructions for manually testing the Gateway through Postman.

This included:

- Identifying the API endpoints to test.
- Preparing example HTTP requests.
- Generating JSON request bodies.
- Explaining the required HTTP headers.
- Describing expected HTTP responses.
- Providing instructions to configure and test different provider failure scenarios.

These instructions helped establish a consistent manual testing process before and alongside automation.

### 2.6 Testing Scenarios and Installation Procedures

ChatGPT was used to prepare the commands and steps required to install, configure, and test the project.

This included instructions for:

- Building application Docker images.
- Pushing images to a container registry.
- Deploying applications using Helm.
- Accessing application endpoints.
- Configuring provider failure scenarios.
- Running manual and automated tests.
- Checking application logs and monitoring metrics.

The generated steps were followed, verified, and adjusted wherever necessary.

### 2.7 Troubleshooting and Technical Understanding

ChatGPT was used throughout development to understand errors and investigate unexpected behavior.

Examples include:

- Understanding HTTP error responses such as 429, 500, 502, 503, and 504.
- Investigating retry behavior.
- Understanding timeout and provider availability issues.
- Analyzing circuit-breaker behavior.
- Troubleshooting script execution errors.
- Interpreting application logs and monitoring metrics.
- Understanding test results and identifying areas requiring changes.

## 3. Review and Validation of AI-Generated Work

AI-generated code and scripts were not blindly implemented.

The development process followed an iterative approach:

1. Provided project requirements and prompts to ChatGPT.
2. Used the generated code, scripts, commands, or instructions as an initial implementation.
3. Reviewed the generated output to understand its purpose and verify whether it matched the project requirements.
4. Executed the code or scripts in the actual project environment.
5. Identified errors, missing functionality, or areas requiring improvement.
6. Modified the implementation wherever needed.
7. Executed the modified implementation again.
8. Verified the final behavior through application testing, HTTP responses, logs, generated reports, and monitoring dashboards.

This review-and-test process was followed for application code, deployment configurations, automation scripts, and testing procedures.

Only after reviewing and validating the implementation were the final changes incorporated into the project.

## 4. Benefits of Using AI Assistance

Using ChatGPT throughout the development process provided several benefits:

- Reduced repetitive manual work.
- Accelerated initial code and script generation.
- Helped maintain consistency across Bash and PowerShell automation.
- Provided structured testing instructions.
- Helped identify and troubleshoot implementation issues.
- Improved understanding of application behavior and reliability mechanisms.
- Supported preparation of technical documentation.
- Allowed more time to be spent reviewing, testing, and validating the actual implementation.

## 5. Human Review and Responsibility

ChatGPT was used as a development assistant, not as a replacement for implementation, testing, or technical decision-making.

Generated suggestions were reviewed, tested, and modified where necessary before being incorporated into the project.

The final implementation was validated through actual execution of the applications, testing scripts, API requests, and monitoring tools.

Responsibility for reviewing the generated output, making necessary changes, and verifying the final project behavior remained part of the development process.

## 6. Conclusion

ChatGPT was used throughout the development of this AI Gateway SRE assessment project, from initial application code generation to automated testing, monitoring setup, troubleshooting, and documentation.

It helped reduce manual effort and improve consistency in the development workflow.

However, generated code and scripts were not implemented without review. They were examined, executed, modified wherever required, and tested again before being incorporated into the final project.

This approach allowed AI assistance to improve development efficiency while keeping implementation review and validation an essential part of the engineering process.