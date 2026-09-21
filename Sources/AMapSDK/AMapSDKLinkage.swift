// Empty placeholder target.
//
// It exists only to give the linkerSettings in Package.swift somewhere to live: a
// binaryTarget cannot declare the system libraries and frameworks it depends on, and the
// four AMap SDKs need z / c++ / GLKit / OpenGLES and others, which used to be declared by
// the podspecs' spec.libraries / spec.frameworks.
//
// Do not add implementation code here.
//
// ---
//
// 空占位 target。
//
// 存在的唯一目的是给 Package.swift 里的 linkerSettings 找一个落脚点 —— binaryTarget
// 无法声明系统库和系统 framework 依赖，而高德四个 SDK 需要 z / c++ / GLKit / OpenGLES
// 等，这些原本由 podspec 的 spec.libraries / spec.frameworks 声明。
//
// 不要往这里加实现代码。
