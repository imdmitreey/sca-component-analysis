# Component analysis

Java/Maven component analysis with Syft, Grype and GitHub Actions.

The initial pom.xml intentionally contains a vulnerable teaching dependency. CI analyses the current pom.xml; a correction must change that file in a pull request. The separate pom-replace.xml and pom-exclude.xml are reference teaching states, not ways to bypass the gate.

Runtime dependencies are inventoried and scanned. Passing the Critical threshold does not mean zero vulnerabilities. The application JAR is built and tested but is not itself included in the runtime SBOM.

See [CI setup](ci/README.md), [algorithm](ci/Алгоритм.md), [operating procedure](ci/Регламент_SCA.md) and [acceptance plan](ci/Приемка_CI.md).

The thesis PDF, personal documents and historical workstation logs are not included. Hosted CI and branch protection are not claimed verified until actual run records exist.

CI acceptance: this branch first verifies that the unchanged vulnerable dependency blocks merging, then applies the dependency correction.
