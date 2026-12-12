@tool
class_name MdDoc
extends Resource
## 一个 Markdown 文件在资源系统里的表示。
##
## 这里不存正文：正文始终由阅读器从磁盘现读，好处是外部编辑器改完立刻能刷新，
## 也避免资源缓存里留一份过期内容。本类型存在的意义是让编辑器知道
## 「.md 是一种可以被自定义编辑器打开的资源」，从而把双击分派给我们。

## 文件路径，一定是 res:// 或 user:// 开头的全局路径
@export var path: String = ""
