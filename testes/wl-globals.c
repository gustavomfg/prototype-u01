#include <stdio.h>
#include <wayland-client.h>
static void g(void*d,struct wl_registry*r,uint32_t n,const char*i,uint32_t v){(void)d;(void)r;(void)n;(void)v;printf("%s\n",i);}
static void gr(void*d,struct wl_registry*r,uint32_t n){(void)d;(void)r;(void)n;}
static const struct wl_registry_listener l={g,gr};
int main(){struct wl_display*d=wl_display_connect(NULL);if(!d){puts("SEM CONEXAO");return 1;}
struct wl_registry*r=wl_display_get_registry(d);wl_registry_add_listener(r,&l,0);wl_display_roundtrip(d);return 0;}
