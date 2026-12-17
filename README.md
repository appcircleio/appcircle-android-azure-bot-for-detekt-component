# Appcircle _Azure DevOps Bot for Detekt Report_ component

Bot script that allows Detekt outputs to make changes to Azure DevOps Pull Requests.

## Required Inputs

- `AC_AZURE_ORG_NAME`: Azure DevOps Organization Name
- `AC_AZURE_PROJECT_NAME`: Azure DevOps Project Name
- `AC_AZURE_REPO_NAME`: Azure DevOps Repository Name
- `AC_AZURE_BASE_URL`: Azure DevOps Base URL
- `AC_AZURE_API_KEY`: Azure DevOps API Key
- `AC_DETEKT_FILE_PATH`: Detekt File Path
- `AC_DOMAIN_NAME`: Appcircle Domain Name
- `AC_AZURE_API_VERSION`: Appcircle Domain Name. For example: `7.1`

## Running tests

Requires [RSpec](https://rspec.info) gem and Ruby standard library (Coverage). No Gemfile or Bundler needed. The tests do not need the `nokogiri` gem, a network connection or a real Detekt report.

```bash
ruby test/test_main.rb
```

A coverage report is printed at the end of each run.
