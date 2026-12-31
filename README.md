# shader-compiler

Use this package to turn kernels written with shader into a GPU's language, from the WebAssembly module Swift compiles them to.

Class: composition.

Licence: AGPL 3.0 only, or the [commercial licence](https://rule.codes/licence), from €2,000 a year.

## Install

- `.package(url: "https://github.com/rule-codes/shader-compiler", branch: "main")`
- `.product(name: "Shader Compiler", package: "shader-compiler")`
- `.product(name: "Shader Compiler Package", package: "shader-compiler")`, which needs `traits: ["Package"]` on the `.package` line

Module `Either` here has the same name as the one of pointfreeco/swift-prelude; to use both, write:

`.product(name: "Either", package: "swift-prelude", moduleAliases: ["Either": "PointFreeEither"])`

Module `Tagged` here has the same name as the one of pointfreeco/swift-tagged; to use both, write:

`.product(name: "Tagged", package: "swift-tagged", moduleAliases: ["Tagged": "PointFreeTagged"])`

## Products

- `Shader Compiler` (library)
- `Shader Compiler Package` (library)

## Traits

- `Package`

## Platforms

- macOS 27
- iOS 27
- tvOS 27
- watchOS 27
- visionOS 27

## Interface

### Shader_Compiler

- `Shader.Compiler` (enum)
- `Shader.Compiler.Error` (enum)
- `Shader.Compiler.File` (struct)
- `Shader.Compiler.Language` (enum)
