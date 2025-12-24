typedef __builtin_va_list va_list;
#define va_start(ap, last) __builtin_va_start(ap, last)
#define va_arg(ap, type)   __builtin_va_arg(ap, type)
#define va_end(ap)         __builtin_va_end(ap)

void putc(char c)
{
	*(volatile char*)0x11000 = c;
}

void puts(const char *s)
{
	while (*s) putc(*s++);
}

void *memcpy(void *dest, const void *src, int n)
{
	while (n) {
		n--;
		((char*)dest)[n] = ((char*)src)[n];
	}
	return dest;
}

void printf(const char *format, ...)
{
	const char *p;
	va_list args;
	
	va_start(args, format);
	
	for (p = format; *p != '\0'; p++) {
		if (*p != '%') {
			putc(*p);
			continue;
		}
		
		p++;
		switch (*p) {
			case 'd': {
				int num = va_arg(args, int);
				if (num < 0) {
					putc('-');
					num = -num;
				}
				
				// 转换为十进制字符串
				char buf[16];
				int i = 0;
				if (num == 0) {
					buf[i++] = '0';
				} else {
					while (num > 0) {
						buf[i++] = '0' + (num % 10);
						num /= 10;
					}
				}
				
				// 反向输出
				while (i > 0) {
					putc(buf[--i]);
				}
				break;
			}
			case 'x': {
				unsigned int num = va_arg(args, unsigned int);
				
				// 转换为十六进制字符串
				char buf[16];
				int i = 0;
				if (num == 0) {
					buf[i++] = '0';
				} else {
					while (num > 0) {
						int digit = num % 16;
						if (digit < 10) {
							buf[i++] = '0' + digit;
						} else {
							buf[i++] = 'a' + (digit - 10);
						}
						num /= 16;
					}
				}
				
				// 反向输出
				while (i > 0) {
					putc(buf[--i]);
				}
				break;
			}
			case 's': {
				char *str = va_arg(args, char*);
				puts(str);
				break;
			}
			case 'c': {
				char c = va_arg(args, int);
				putc(c);
				break;
			}
			default:
				putc(*p);
				break;
		}
	}
	
	va_end(args);
}

void main()
{
	int led_state = 0;
	
	while (1) {
		// 翻转 LED
		led_state = !led_state;
		*(volatile int*)0x10004 = led_state;
		
		unsigned int n = *(volatile unsigned int*)0x12000;
		printf("Data at 0x12000: %d\r\n", n);
		
		// 软件延迟
		volatile int i;
		for (i = 0; i < 1000000; i++);
	}
}
