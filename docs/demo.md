# 渲染压力测试

这份文档把插件支持的语法都堆了一遍，用来肉眼检查渲染是否正常。

![渲染效果示意](assets/banner.png)

## 一、标题层级

### 三级标题 · 用强调色

#### 四级标题 · 用正文字色

##### 五级标题

###### 六级标题，到这里基本只用于分节

Setext 风格的大标题
==================

Setext 风格的二级标题
--------------------

## 二、行内格式

这一段测试各种混排：**粗体**、*斜体*、***粗斜体***、~~删除线~~、`inline_code()`。中英文混排时 **bold English text** 和中文之间不应该粘连。

链接分两种，站内和站外：[去读使用说明](../README.md)、[Godot 官方文档](https://docs.godotengine.org/zh-cn/4.x/)，以及自动链接 <https://godotengine.org>。

需要强制换行的话，行尾加两个空格  
就像这样，这是一行独立的新文本。

## 三、列表

### 无序列表（含嵌套）

- 第一层项目
- 第一层项目，带一点较长描述，用来检查自动换行在这种悬挂缩进下是否正常工作
  - 第二层，缩进两个空格
  - 第二层
    - 第三层，缩进继续加深
- 回到第一层

### 有序列表

1. 安装插件
2. 启用插件
3. 打开 Dock
4. 选中文件
   1. 这是嵌套的子步骤
   2. 另一个子步骤

### 任务列表

- [x] 解析器写完
- [x] 渲染器写完
- [ ] 加上原位预览
- [ ] 支持脚注

## 四、代码块

行内代码展示 `MdParser.parse(text)`，块级代码带语言角标：

```gdscript
@tool
extends EditorPlugin

func _enter_tree() -> void:
	var dock := MarkdownDock.new()
	add_control_to_dock(EditorPlugin.DOCK_SLOT_RIGHT_BL, dock)
```

不带语言标记的代码块：

```
plain text block
  缩进要保留
	tabs 也要保留
```

Python 示例：

```python
def render(blocks):
    for block in blocks:
        if block["type"] == "heading":
            print("#" * block["level"], block["text"])
```

## 五、引用

> 单段引用，用来检查左侧竖线和文字颜色。
> 同一段里的第二行会接在一起。

> 引用里的第一段。
>
> 引用里的第二段，中间隔了一个空行。
>
> - 引用里还能放列表
> - 第二项
>
> ```gdscript
> # 引用里也能放代码块
> print("nested")
> ```

## 六、表格

左对齐、居中、右对齐三种对齐方式：

| 项目 | 状态 | 耗时 |
| :--- | :---: | ---: |
| 解析 | 完成 | 1.2 ms |
| 渲染 | 完成 | 8.7 ms |
| 表格布局 | 完成 | 0.4 ms |

带长内容的表格，检查单元格内换行：

| 参数 | 说明 |
| --- | --- |
| `base_dir` | 当前解析的 Markdown 文件所在目录，用于解析图片和站内链接的相对路径 |
| `on_link` | 点击链接时的回调，站内 `.md` 会直接在当前 Dock 里打开 |
| `on_image_request` | 远程图片的下载回调，由 Dock 层用 HTTPRequest 异步完成 |

## 七、分割线与收尾

---

`***` 也是分割线：

***

到这里所有语法都覆盖完了。如果哪一块排版不对，问题基本能定位到 `md_parser.gd`（解析）或 `md_renderer.gd`（绘制）中的对应分支。
