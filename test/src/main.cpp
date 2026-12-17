// Both headers live outside src/ and are reached only through the
// include properties Premake writes (externalincludedirs, includedirsafter).
#include <ext_header.h>
#include <after_header.h>
#include <stdio.h>

int main()
{
	printf("ext=%d after=%d\n", EXT_VALUE, AFTER_VALUE);
	return (EXT_VALUE + AFTER_VALUE == 42) ? 0 : 1;
}
