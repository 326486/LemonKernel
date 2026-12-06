package com.lemon.kernel.plugin;

import com.lemon.kernel.registry.Tool;
import java.util.List;

/**
 * 插件 SPI：任何工具来源（内置类/动态class/json模板/脚本）都实现它。
 * 内核启动与热重载时，通过 ServiceLoader 或目录扫描发现实现。
 */
public interface ToolProvider {
    /** 插件唯一标识 */
    String id();

    /** 本插件声明的全部工具 */
    List<Tool> tools();
}
