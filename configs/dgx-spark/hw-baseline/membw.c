#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <omp.h>
#define N (256UL*1024*1024) /* 256M doubles = 2 GiB per array */
int main(){
  double *a=aligned_alloc(64,N*8),*b=aligned_alloc(64,N*8),*c=aligned_alloc(64,N*8);
  #pragma omp parallel for
  for(size_t i=0;i<N;i++){a[i]=1;b[i]=2;c[i]=0;}
  const char*names[]={"Copy","Scale","Add","Triad"};double best[4]={1e9,1e9,1e9,1e9};
  for(int r=0;r<5;r++){double t;
    t=omp_get_wtime();
    #pragma omp parallel for
    for(size_t i=0;i<N;i++)c[i]=a[i]; t=omp_get_wtime()-t; if(t<best[0])best[0]=t;
    t=omp_get_wtime();
    #pragma omp parallel for
    for(size_t i=0;i<N;i++)b[i]=3.0*c[i]; t=omp_get_wtime()-t; if(t<best[1])best[1]=t;
    t=omp_get_wtime();
    #pragma omp parallel for
    for(size_t i=0;i<N;i++)c[i]=a[i]+b[i]; t=omp_get_wtime()-t; if(t<best[2])best[2]=t;
    t=omp_get_wtime();
    #pragma omp parallel for
    for(size_t i=0;i<N;i++)a[i]=b[i]+3.0*c[i]; t=omp_get_wtime()-t; if(t<best[3])best[3]=t;
  }
  double bytes[4]={2,2,3,3};
  for(int k=0;k<4;k++)printf("%-6s %7.1f GB/s\n",names[k],bytes[k]*N*8/best[k]/1e9);
  int nt=0;
  #pragma omp parallel
  {
    #pragma omp master
    nt=omp_get_num_threads();
  }
  printf("threads %d\n",nt);
}
