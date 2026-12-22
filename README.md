# shader-compiler

Use this package to turn kernels written with shader into a GPU's language, from the WebAssembly module Swift compiles them to.

Class: composition.

Licence: AGPL 3.0 only, or the [commercial licence](https://rule.codes/licence), from €1,000 a year.

## Install

- `.package(url: "https://github.com/rule-codes/shader-compiler", branch: "main")`
- `.product(name: "Shader Compiler", package: "shader-compiler")`

## Products

- `Shader Compiler` (library)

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
