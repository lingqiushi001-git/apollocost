// Decode only authorized shipped image renditions; never opens application data.
#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import <ImageIO/ImageIO.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <dlfcn.h>
@interface NSObject (CatalogImage)
- (id)initWithURL:(NSURL *)url error:(NSError **)error;
- (id)imageWithName:(NSString *)name scaleFactor:(double)scale;
- (CGImageRef)image;
@end
int main(int argc,const char *argv[]){@autoreleasepool {
 if(argc!=2)return 2;
 dlopen("/System/Library/PrivateFrameworks/CoreUI.framework/CoreUI",RTLD_LAZY);
 NSError *error=nil;
 id catalog=[[NSClassFromString(@"CUICatalog") alloc] initWithURL:[NSURL fileURLWithPath:@"/Applications/iCost.app/Contents/Resources/Assets.car"] error:&error];
 if(!catalog){NSLog(@"%@",error);return 1;}
 for(NSString *name in @[@"Currency_CNY",@"Currency_USD",@"Currency_HKD",@"Currency_GBP"]){
  id rendition=[catalog imageWithName:name scaleFactor:3.0];
  CGImageRef image=[rendition image];
  if(!image){NSLog(@"Missing image %@",name);return 1;}
  NSURL *target=[[NSURL fileURLWithPath:[NSString stringWithUTF8String:argv[1]] isDirectory:YES] URLByAppendingPathComponent:[name stringByAppendingString:@".png"]];
  CGImageDestinationRef writer=CGImageDestinationCreateWithURL((__bridge CFURLRef)target,(__bridge CFStringRef)UTTypePNG.identifier,1,NULL);
  if(!writer)return 1;CGImageDestinationAddImage(writer,image,NULL);BOOL ok=CGImageDestinationFinalize(writer);CFRelease(writer);if(!ok)return 1;
  printf("%s %zux%zu\n",name.UTF8String,CGImageGetWidth(image),CGImageGetHeight(image));
 }
}}
