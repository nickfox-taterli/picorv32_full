# PicoRV32 FPGA项目

![系统Block Design](img/bd.png)

这是一个基于PicoRV32软核的FPGA项目,实现了完整的RISC-V 32位处理器系统,包含内存映射外设和调试工具.

## 项目概述

本项目采用PicoRV32作为核心处理器,通过AXI4-Lite总线连接各种外设,实现了简单但功能完整的嵌入式系统.项目设计注重实用性和抠门性,解决某些操作RTL很不好操作的问题(比如MDIO适配多个PHY,SDIO RTL上实现FatFs等).

我的实现版本是Vivado 2024.2,没用到什么特殊IP,按理说大多数版本都可以.

### 主要特性

- **PicoRV32 RISC-V 32位处理器核心**
- **AXI4-Lite总线架构**
- **内存映射外设**:GPIO,UART,定时器
- **UART程序下载**
- **完整的固件开发环境**

## 硬件架构

### 地址空间分配

| 地址范围 | 大小 | 功能 | 说明 |
|---------|------|------|------|
| 0x0000_0000 - 0x0000_FFFF | 64KB | 存储器 | BRAM,存储代码和运行时 |
| 0x0001_0000 - 0x0001_0FFF | 4KB | GPIO控制器 | 仅输出模式,GPIO0控制PicoRV32复位 |
| 0x0001_1000 - 0x0001_1FFF | 4KB | UART控制器 | 串口通信,背压,轮询 |
| 0x0001_2000 - 0x0001_2FFF | 4KB | 定时器 | 只读,每毫秒递增1 |

### 外设详细说明

#### GPIO (0x10000 - 0x10FFF)
- **仅输出模式**
- **GPIO0**: PicoRV32复位控制(低电平有效)
- **注意**: PicoRV32运行时必须完全复位后才能重新烧录程序

#### UART (0x11000 - 0x11FFF)

- **写入操作**: 具有背压机制,当UART忙时会等待
- **读取操作**: 
  - bit9 = 1: 数据无效
  - bit9 = 0: 数据有效
  - bit7-0: 接收到的数据
- **通信方式**: 轮询读取

#### 定时器 (0x12000 - 0x12FFF)
- **仅读取操作**
- **精度**: 1毫秒递增
- **用途**: 系统时间基准和延时测量

## 目录结构

```
/
├── constrs/                  # FPGA约束文件
│   └── picorv32.xdc         # Xilinx约束文件
├── firmware/                 # 固件代码
│   ├── firmware.c           # 主程序源码
│   ├── firmware.S           # 启动汇编代码
│   ├── firmware.lds         # 链接脚本
│   └── Makefile             # 编译脚本
├── rtl/                      # RTL设计文件
│   ├── picorv32.v           # PicoRV32处理器核心
│   ├── axil_*.v             # AXI4-Lite外设模块
│   ├── uart.v               # UART核心模块
│   └── bd/                  # Vivado Block Design
└── utils/                    # 工具脚本
    └── loader.py            # UART程序下载工具
```

## 快速开始

### 1. 环境准备

#### 编译器安装
需要自行安装RISC-V交叉编译工具链.推荐使用预编译的工具链或从源码编译.

修改 `firmware/Makefile` 中的编译器路径:
```makefile
CC = /path/to/your/riscv32-unknown-elf-gcc
OBJCOPY = /path/to/your/riscv32-unknown-elf-objcopy
```

#### 依赖安装
```bash
# Python依赖(用于程序下载)
pip install pyserial
```

### 2. 固件编译

```bash
cd firmware
make clean    # 清理之前的编译结果
make all      # 编译生成firmware.bin
```

编译成功后会生成 `firmware.bin` 文件,这是可以烧录到FPGA的二进制固件.

### 3. 程序下载

使用UART下载工具将固件烧录到FPGA:

```bash
python3 utils/loader.py --bin firmware/firmware.bin --addr 0x0 --verify --port /dev/ttyUSB0 --baud 115200
```

#### 下载工具参数说明

- `--bin`: 指定要下载的二进制文件路径
- `--addr`: 指定下载地址(默认0x0)
- `--verify`: 下载后进行校验
- `--port`: 串口设备路径(默认/dev/ttyUSB0)
- `--baud`: 串口波特率(默认115200)
- `--chunk`: 每包数据大小(默认252字节)

## 固件开发

### 固件示例分析

项目包含一个示例固件,演示了基本的GPIO控制和串口通信:

```c
void main() {
    int led_state = 0;
    
    while (1) {
        // 翻转LED状态
        led_state = !led_state;
        *(volatile int*)0x10004 = led_state;  // 写入GPIO1
        
        // 读取定时器并输出
        unsigned int timer_val = *(volatile unsigned int*)0x12000;
        printf("Timer value: %d\r\n", timer_val);
        
        // 软件延时
        for (volatile int i = 0; i < 1000000; i++);
    }
}
```

### 内存映射操作

#### GPIO操作
```c
// 写入GPIO
#define GPIO_BASE 0x10000
*(volatile int*)(GPIO_BASE + 4) = value;  // GPIO1
```

#### UART操作
```c
// 发送字符
#define UART_BASE 0x11000
*(volatile char*)UART_BASE = 'A';

// 接收字符(轮询方式)
unsigned int uart_status = *(volatile unsigned int*)UART_BASE;
if (!(uart_status & (1 << 9))) {  // 数据有效
    char received = uart_status & 0xFF;
}
```

#### 定时器操作
```c
// 读取当前时间戳
#define TIMER_BASE 0x12000
unsigned int timestamp = *(volatile unsigned int*)TIMER_BASE;
```

## FPGA实现

### Block Design

项目使用Vivado Block Design进行系统集成,包含以下主要模块:

1. **PicoRV32 AXI处理器**: 主处理器核心
2. **AXI BRAM控制器**: 程序存储器接口
3. **AXI GPIO控制器**: GPIO外设
4. **AXI UART控制器**: 串口通信
5. **AXI定时器**: 系统定时器
6. **时钟和复位管理**: 100MHz系统时钟

### 约束文件

约束文件定义了FPGA引脚映射:
- 时钟输入:100MHz
- UART引脚:TX/RX
- GPIO引脚:LED控制等
- 复位信号:系统复位

## 调试和测试

### 串口调试

连接UART到PC,使用串口终端工具查看输出:

![UART结构图](img/uart.png)

```bash
minicom -D /dev/ttyUSB0 -b 115200
```

## 注意事项

1. **复位管理**: PicoRV32运行时必须完全复位后才能重新烧录程序
2. **串口背压**: UART写入操作是背压
3. **设计抠门**: 本设计是为了最小资源来塞一个还算实用的小软核

本项目主要用于学习和研究目的,在实际工程应用中请进行充分测试.
