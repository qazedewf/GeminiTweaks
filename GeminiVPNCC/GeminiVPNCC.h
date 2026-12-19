#import <UIKit/UIKit.h>

@interface CCUIToggleModule : NSObject
@property (nonatomic, assign, getter=isSelected) BOOL selected;
@property (nonatomic, readonly, copy) UIImage *iconGlyph;
@property (nonatomic, readonly, copy) UIImage *selectedIconGlyph;
@property (nonatomic, readonly, copy) UIColor *selectedColor;
- (void)refreshState;
@end

@interface GeminiVPNCC : CCUIToggleModule
@end
